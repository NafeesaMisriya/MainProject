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
from app.schemas.route import RouteOptions
from app.services.providers.geoapify_routing import GeoapifyRoutingProvider
from app.services.providers.ors_routing import OpenRouteServiceRoutingProvider
from app.services.providers.registry import ProviderRegistry
from app.services.route_service import RouteDiscoveryService, label_and_rank_alternatives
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


async def test_ors_alternatives_avoid_features_extra_info_and_step_waypoints() -> None:
    captured_body: dict = {}
    ors_payload = {
        "features": [
            {
                "type": "Feature",
                "geometry": {
                    "type": "LineString",
                    "coordinates": [[76.62, 10.06], [76.70, 10.07], [76.80, 10.08]],
                },
                "properties": {
                    "summary": {"distance": 22000.0, "duration": 1500.0},
                    "extras": {
                        "tollways": {"summary": [{"value": 1, "distance": 5000.0, "amount": 22.7}]},
                        "waycategory": {"summary": [{"value": 1, "distance": 12000.0}]},
                        "surface": {"summary": [{"value": 1, "amount": 100.0}]},
                    },
                    "segments": [
                        {
                            "steps": [
                                {
                                    "instruction": "Turn right onto NH 85",
                                    "name": "NH 85",
                                    "distance": 12000.0,
                                    "duration": 800.0,
                                    "type": 1,
                                    "way_points": [0, 1],
                                },
                                {
                                    "instruction": "Arrive at destination",
                                    "name": "-",
                                    "distance": 10000.0,
                                    "duration": 700.0,
                                    "type": 10,
                                    "way_points": [1, 2],
                                },
                            ]
                        }
                    ],
                },
            },
            {
                "type": "Feature",
                "geometry": {
                    "type": "LineString",
                    "coordinates": [[76.62, 10.06], [76.71, 10.09], [76.80, 10.08]],
                },
                "properties": {
                    "summary": {"distance": 24000.0, "duration": 1700.0},
                    "extras": {
                        "tollways": {"summary": [{"value": 0, "distance": 24000.0}]},
                    },
                    "segments": [
                        {
                            "steps": [
                                {
                                    "instruction": "Continue straight on Bypass",
                                    "name": "Bypass",
                                    "distance": 24000.0,
                                    "duration": 1700.0,
                                    "type": 6,
                                    "way_points": [0, 2],
                                }
                            ]
                        }
                    ],
                },
            },
        ]
    }

    def handler(request: httpx.Request) -> httpx.Response:
        import json as _json

        captured_body.update(_json.loads(request.content.decode()))
        return httpx.Response(200, json=ors_payload)

    async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as client:
        provider = OpenRouteServiceRoutingProvider(api_key="test-ors", http_client=client)
        routes = await provider.compute_routes(
            origin=GeoPoint(latitude=10.06, longitude=76.62),
            destination=GeoPoint(latitude=10.08, longitude=76.80),
            options=RouteOptions(
                preference="easiest",
                avoid_tolls=True,
                avoid_highways=True,
                include_alternatives=True,
            ),
        )

    assert captured_body["preference"] == "recommended"
    assert captured_body["options"]["avoid_features"] == ["tollways", "highways"]
    assert captured_body["alternative_routes"]["target_count"] == 3
    assert "tollways" in captured_body["extra_info"]
    assert len(routes) == 2
    assert routes[0].has_tolls is True
    assert routes[0].has_highways is True
    assert routes[0].steps[0].start_point_index == 0
    assert routes[0].steps[0].end_point_index == 1
    assert routes[0].steps[0].road_name == "NH 85"
    assert routes[0].traffic_data_source == "static_estimate"
    assert routes[1].has_tolls is False

    # Honest easiest-route ranking: slower route with fewer turns is selected for "easiest"
    # and MUST NOT be falsely labelled "Fastest"!
    ranked = label_and_rank_alternatives(routes, preference="easiest")
    assert ranked[0].route_id == "ors-1"
    assert "Easiest" in ranked[0].label
    assert "Fastest" not in ranked[0].label


async def test_route_alternatives_endpoint_and_geoapify_fallback(
    tmp_path: Path, make_test_settings
) -> None:
    db_file = tmp_path / "p0_alternatives.db"
    _migrate_temp_db(db_file)
    settings = make_test_settings(
        database_url=f"sqlite+aiosqlite:///{db_file.as_posix()}",
        routing_provider="local_fixture",
    )
    app = create_app(settings_override=settings)
    try:
        async with AsyncClient(
            transport=ASGITransport(app=app), base_url="http://testserver"
        ) as client:
            resp = await client.post(
                "/api/v1/routes/alternatives",
                json={
                    "origin": {"latitude": 10.06, "longitude": 76.62},
                    "destination": {"latitude": 10.09, "longitude": 77.06},
                    "options": {
                        "preference": "easiest",
                        "avoid_tolls": True,
                        "include_alternatives": True,
                    },
                },
                headers={"X-RouteWise-Client-Id": "alt-guest-1"},
            )
            assert resp.status_code == 200
            data = resp.json()
            assert data["limited_mode"] is False
            assert data["selected_route"] is not None
            assert len(data["alternatives"]) == 2
            assert "Easiest" in data["selected_route"]["label"]
    finally:
        await app.state.engine.dispose()

    # Verify GeoapifyRoutingProvider parses MultiLineString + less_maneuvers + approximated traffic
    geo_payload = {
        "features": [
            {
                "geometry": {
                    "type": "MultiLineString",
                    "coordinates": [[[76.62, 10.06], [76.80, 10.08]]],
                },
                "properties": {
                    "distance": 21000.0,
                    "time": 1600.0,
                    "toll": False,
                    "legs": [
                        {
                            "steps": [
                                {
                                    "distance": 21000.0,
                                    "time": 1600.0,
                                    "from_index": 0,
                                    "to_index": 1,
                                    "instruction": {
                                        "text": "Drive east on NH 85",
                                        "type": "Straight",
                                    },
                                }
                            ]
                        }
                    ],
                },
            }
        ]
    }
    async with httpx.AsyncClient(
        transport=httpx.MockTransport(lambda _r: httpx.Response(200, json=geo_payload))
    ) as client:
        geo = GeoapifyRoutingProvider(api_key="test-geo", http_client=client)
        plan = await geo.compute_route(
            origin=GeoPoint(latitude=10.06, longitude=76.62),
            destination=GeoPoint(latitude=10.08, longitude=76.80),
            options=RouteOptions(preference="easiest", avoid_tolls=True),
        )
    assert plan.provider == "geoapify"
    assert plan.traffic_data_source == "approximated"
    assert plan.has_tolls is False
    assert plan.steps[0].start_point_index == 0
    assert plan.steps[0].end_point_index == 1


async def test_remove_stop_enforces_ownership_preserves_original_destination(
    tmp_path: Path, make_test_settings
) -> None:
    db_file = tmp_path / "p0_remove_stop.db"
    _migrate_temp_db(db_file)
    settings = make_test_settings(
        database_url=f"sqlite+aiosqlite:///{db_file.as_posix()}",
        routing_provider="local_fixture",
    )
    app = create_app(settings_override=settings)
    try:
        async with AsyncClient(
            transport=ASGITransport(app=app), base_url="http://testserver"
        ) as client:
            owner = {"X-RouteWise-Client-Id": "stop-owner"}
            intruder = {"X-RouteWise-Client-Id": "stop-intruder"}
            origin = {"latitude": 10.06, "longitude": 76.62}
            munnar = {
                "place_id": "dest:munnar",
                "name": "Munnar",
                "location": {"latitude": 10.09, "longitude": 77.06},
            }

            start = await client.post(
                "/api/v1/journeys",
                json={"origin": origin, "destination": munnar},
                headers=owner,
            )
            assert start.status_code == 201
            jid = start.json()["journey"]["journey_id"]

            added = await client.post(
                f"/api/v1/journeys/{jid}/stops",
                json={
                    "place_id": "stop:cafe",
                    "name": "Highway Cafe",
                    "location": {"latitude": 10.075, "longitude": 76.80},
                    "current_location": origin,
                },
                headers=owner,
            )
            assert added.status_code == 200
            stop_id = added.json()["journey"]["stops"][0]["stop_id"]

            # Intruder cannot remove owner's stop
            blocked = await client.delete(
                f"/api/v1/journeys/{jid}/stops/{stop_id}",
                params={"lat": 10.06, "lng": 76.62},
                headers=intruder,
            )
            assert blocked.status_code == 404

            # Owner removes stop -> original destination preserved & active_target restored
            removed = await client.delete(
                f"/api/v1/journeys/{jid}/stops/{stop_id}",
                params={"lat": 10.06, "lng": 76.62},
                headers=owner,
            )
            assert removed.status_code == 200
            body = removed.json()
            assert body["journey"]["stops"] == []
            assert body["journey"]["original_destination"]["place_id"] == "dest:munnar"
            assert body["journey"]["active_target"]["place_id"] == "dest:munnar"
            assert body["route"] is not None
    finally:
        await app.state.engine.dispose()


def test_ors_directions_base_url_uses_migrated_heigit_host() -> None:
    from app.services.providers.ors_routing import ORS_DIRECTIONS_BASE_URL

    assert ORS_DIRECTIONS_BASE_URL == (
        "https://api.heigit.org/openrouteservice/v2/directions"
    )
    assert "api.openrouteservice.org" not in ORS_DIRECTIONS_BASE_URL


def test_remaining_route_slicing_excludes_passed_places_and_ranks_dietary_preferences() -> None:
    from app.schemas.place import CanonicalPlace
    from app.schemas.preferences import UserPreferencesSchema
    from app.services.recommendation_engine import RecommendationEngine
    from app.services.route_service import (
        is_place_ahead_on_route,
        slice_remaining_route,
    )

    full_route = [
        GeoPoint(latitude=10.06, longitude=76.62),  # Kothamangalam start
        GeoPoint(latitude=10.07, longitude=76.72),  # Passed point
        GeoPoint(latitude=10.08, longitude=76.82),  # Current GPS
        GeoPoint(latitude=10.085, longitude=76.94),  # Ahead
        GeoPoint(latitude=10.09, longitude=77.06),  # Munnar destination
    ]
    current_gps = GeoPoint(latitude=10.08, longitude=76.82)
    remaining, user_idx = slice_remaining_route(full_route, current_gps)
    assert user_idx == 2
    assert len(remaining) == 3

    passed_place = GeoPoint(latitude=10.068, longitude=76.70)
    ahead_place = GeoPoint(latitude=10.086, longitude=76.95)
    assert is_place_ahead_on_route(passed_place, full_route, user_idx) is False
    assert is_place_ahead_on_route(ahead_place, full_route, user_idx) is True

    # Dietary + preference match beats popular non-matching place
    prefs = UserPreferencesSchema(
        categories=["restaurant", "tourist_attraction"],
        dietary_preferences=["vegetarian"],
        price_preference="budget",
    )
    veg_place = CanonicalPlace(
        place_id="veg-1",
        provider="geoapify",
        name="Saravana Pure Veg Restaurant",
        category="restaurant",
        categories=["catering.restaurant", "diet.vegetarian"],
        location=ahead_place,
        distance_meters=1500.0,
        price_level=1,
        attribution="Geoapify",
    )
    non_matching_popular = CanonicalPlace(
        place_id="shop-1",
        provider="geoapify",
        name="Mega Mall",
        category="shopping",
        categories=["commercial.shopping_mall"],
        location=ahead_place,
        distance_meters=1500.0,
        rating=4.9,
        review_count=1500,
        attribution="Geoapify",
    )
    engine = RecommendationEngine()
    scored = engine.score_route_candidates(
        candidates=[non_matching_popular, veg_place],
        preferences=prefs,
        max_detour_minutes=15,
        corridor_distances={"veg-1": 120.0, "shop-1": 120.0},
    )
    scored.sort(key=lambda x: x.score, reverse=True)
    assert scored[0].place.place_id == "veg-1"
    assert any("vegetarian" in r.lower() for r in scored[0].reasons)



