"""P0 regression tests: signed-in tier quotas, production corridor quota efficiency, and shared route TTL cache."""

from pathlib import Path

import httpx
from alembic import command
from alembic.config import Config
from app.core.auth import FirebaseRs256TokenVerifier
from app.core.budget import RequestBudgetGuard
from app.core.cache import TTLCache
from app.core.config import Settings
from app.main import create_app
from app.schemas.common import GeoPoint
from app.services.providers.registry import ProviderRegistry
from app.services.route_service import RouteDiscoveryService
from httpx import ASGITransport, AsyncClient
from tests.test_account_auth import generate_test_rsa_cert, sign_firebase_jwt

BACKEND_DIR = Path(__file__).resolve().parents[1]


def _migrate_temp_db(db_file: Path) -> None:
    cfg = Config(str(BACKEND_DIR / "alembic.ini"))
    cfg.set_main_option("script_location", str(BACKEND_DIR / "migrations"))
    cfg.set_main_option("sqlalchemy.url", f"sqlite:///{db_file.as_posix()}")
    command.upgrade(cfg, "head")


def test_signed_in_user_tier_receives_user_quota_not_guest_quota() -> None:
    settings = Settings(
        app_env="production",
        database_url="postgresql://u:p@ep-test.neon.tech/neondb?sslmode=require",
        guest_daily_explore_limit=1,
        user_daily_explore_limit=4,
        guest_daily_route_limit=1,
        user_daily_route_limit=3,
    )
    guard = RequestBudgetGuard(settings)

    # Signed-in tier="user" MUST get user_daily_explore_limit (4), not guest (1)
    for _ in range(4):
        assert guard.check_and_consume_user_quota("firebase:u1", "user", "explore").allowed
    blocked = guard.check_and_consume_user_quota("firebase:u1", "user", "explore")
    assert blocked.allowed is False
    assert blocked.reason == "user_quota"

    # Route quota for tier="user" MUST also get user_daily_route_limit (3)
    for _ in range(3):
        assert guard.check_and_consume_user_quota("firebase:u1", "user", "route").allowed
    assert not guard.check_and_consume_user_quota("firebase:u1", "user", "route").allowed


async def test_corridor_route_request_consumes_at_most_one_explore_slot_in_production() -> None:
    settings = Settings(
        app_env="production",
        database_url="postgresql://u:p@ep-test.neon.tech/neondb?sslmode=require",
        places_provider="local_fixture",
        routing_provider="local_fixture",
        geocoding_provider="local_fixture",
        guest_daily_explore_limit=1,
        guest_daily_route_limit=1,
    )
    registry = ProviderRegistry.from_settings(settings)
    budget = RequestBudgetGuard(settings)
    cache = TTLCache(ttl_seconds=300, max_entries=100)
    service = RouteDiscoveryService(registry=registry, cache=cache, budget=budget)

    res = await service.discover_along_route(
        origin=GeoPoint(latitude=10.06, longitude=76.62),
        destination=GeoPoint(latitude=10.09, longitude=77.06),
        categories=["cafe", "fuel"],
        user_key="guest:prod-phone-1",
        user_tier="guest",
        debug_override=False,
        max_corridor_samples=4,
    )

    assert res.route is not None
    assert res.limited_mode is False
    assert res.limited_reason is None
    assert len(res.places) > 0


async def test_journey_start_reuses_route_ttl_cache_from_route_recommendations(
    tmp_path: Path, make_test_settings
) -> None:
    """Selecting a destination calls /recommendations/route + /journeys; second call must hit cache."""
    db_file = tmp_path / "p0_route_cache.db"
    _migrate_temp_db(db_file)
    settings = make_test_settings(
        database_url=f"sqlite+aiosqlite:///{db_file.as_posix()}",
        places_provider="local_fixture",
        routing_provider="local_fixture",
        geocoding_provider="local_fixture",
        guest_daily_route_limit=1,
        guest_daily_explore_limit=1,
    )
    app = create_app(settings_override=settings)
    try:
        async with AsyncClient(
            transport=ASGITransport(app=app), base_url="http://testserver"
        ) as client:
            headers = {"X-RouteWise-Client-Id": "phone-device-abc"}
            origin = {"latitude": 10.06, "longitude": 76.62}
            dest = {"latitude": 10.09, "longitude": 77.06}

            # 1. /recommendations/route computes and caches route (consumes the 1 route quota slot)
            r1 = await client.post(
                "/api/v1/recommendations/route",
                json={
                    "current_location": origin,
                    "destination": dest,
                    "destination_name": "Munnar",
                },
                headers=headers,
            )
            assert r1.status_code == 200
            assert r1.json()["route"] is not None
            assert r1.json()["limited_mode"] is False

            # 2. /journeys with same origin/destination MUST hit shared route TTL cache
            #    and return the valid route instead of failing with user_quota!
            r2 = await client.post(
                "/api/v1/journeys",
                json={
                    "origin": origin,
                    "destination": {
                        "place_id": "dest:munnar",
                        "name": "Munnar",
                        "location": dest,
                    },
                    "mode": "destination",
                },
                headers=headers,
            )
            assert r2.status_code == 201
            body = r2.json()
            assert body["route"] is not None
            assert len(body["route"]["geometry_points"]) >= 2
            assert body["limited_mode"] is False
            assert body["limited_reason"] is None
    finally:
        await app.state.engine.dispose()


async def test_geocoding_guest_isolation_and_authenticated_quota_identity(
    tmp_path: Path, make_test_settings
) -> None:
    """Verify /geocoding/search isolates guest buckets and pins signed-in users to Firebase UID."""
    db_file = tmp_path / "p0_geocoding_quota.db"
    _migrate_temp_db(db_file)
    project_id = "routewise-geo-auth"
    priv_key, cert_pem = generate_test_rsa_cert()
    cert_client = httpx.AsyncClient(
        transport=httpx.MockTransport(
            lambda _r: httpx.Response(200, json={"kid-1": cert_pem})
        )
    )
    settings = make_test_settings(
        database_url=f"sqlite+aiosqlite:///{db_file.as_posix()}",
        firebase_project_id=project_id,
        geocoding_provider="local_fixture",
        guest_daily_search_limit=1,
        user_daily_search_limit=2,
    )
    app = create_app(settings_override=settings)
    app.state.token_verifier = FirebaseRs256TokenVerifier(
        project_id=project_id, http_client=cert_client
    )

    try:
        async with AsyncClient(
            transport=ASGITransport(app=app), base_url="http://testserver"
        ) as client:
            # 1. Guest A consumes its 1 daily search slot, then second distinct query hits 429
            ga_1 = await client.get(
                "/api/v1/geocoding/search",
                params={"q": "Munnar"},
                headers={"X-RouteWise-Client-Id": "guest-search-a"},
            )
            assert ga_1.status_code == 200
            assert len(ga_1.json()) >= 1

            ga_2 = await client.get(
                "/api/v1/geocoding/search",
                params={"q": "Kochi"},
                headers={"X-RouteWise-Client-Id": "guest-search-a"},
            )
            assert ga_2.status_code == 429

            # 2. Guest B has an independent quota bucket and succeeds on Kochi
            gb_1 = await client.get(
                "/api/v1/geocoding/search",
                params={"q": "Kochi"},
                headers={"X-RouteWise-Client-Id": "guest-search-b"},
            )
            assert gb_1.status_code == 200
            assert len(gb_1.json()) >= 1

            # 3. Missing/blank client ID is handled safely (falls back to guest:local-guest)
            anon = await client.get(
                "/api/v1/geocoding/search",
                params={"q": "Aluva"},
                headers={"X-RouteWise-Client-Id": "   "},
            )
            assert anon.status_code == 200

            # 4. Invalid Bearer token is rejected with 401 even for a cached query
            invalid_tok = await client.get(
                "/api/v1/geocoding/search",
                params={"q": "Munnar"},
                headers={"Authorization": "Bearer forged.jwt.token"},
            )
            assert invalid_tok.status_code == 401

            # 5. Authenticated Firebase user gets signed-in tier (limit=2) and cannot
            #    reset or alter quota identity by rotating X-RouteWise-Client-Id
            user_tok = sign_firebase_jwt(
                private_key=priv_key,
                kid="kid-1",
                project_id=project_id,
                sub="uid-search-user-1",
                name="Neha",
            )
            u_1 = await client.get(
                "/api/v1/geocoding/search",
                params={"q": "Thrissur"},
                headers={
                    "Authorization": f"Bearer {user_tok}",
                    "X-RouteWise-Client-Id": "device-header-1",
                },
            )
            assert u_1.status_code == 200

            u_2 = await client.get(
                "/api/v1/geocoding/search",
                params={"q": "Kozhikode"},
                headers={
                    "Authorization": f"Bearer {user_tok}",
                    "X-RouteWise-Client-Id": "device-header-2",
                },
            )
            assert u_2.status_code == 200

            # 3rd uncached query MUST hit 429 even with a brand-new X-RouteWise-Client-Id
            u_3 = await client.get(
                "/api/v1/geocoding/search",
                params={"q": "Kottayam"},
                headers={
                    "Authorization": f"Bearer {user_tok}",
                    "X-RouteWise-Client-Id": "device-header-3",
                },
            )
            assert u_3.status_code == 429
    finally:
        await cert_client.aclose()
        await app.state.engine.dispose()

