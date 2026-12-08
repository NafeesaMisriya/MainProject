"""API integration tests for Explore mode, geohash caching, quotas, and feedback."""

from pathlib import Path

from alembic import command
from alembic.config import Config
from app.core.budget import DEBUG_QUOTA_OVERRIDE_HEADER
from app.main import create_app
from httpx import ASGITransport, AsyncClient

BACKEND_DIR = Path(__file__).resolve().parents[1]


def _migrate_temp_db(db_file: Path) -> None:
    cfg = Config(str(BACKEND_DIR / "alembic.ini"))
    cfg.set_main_option("script_location", str(BACKEND_DIR / "migrations"))
    cfg.set_main_option("sqlalchemy.url", f"sqlite:///{db_file.as_posix()}")
    command.upgrade(cfg, "head")


async def test_explore_proactive_feed_cache_hit_and_feedback_loop(
    tmp_path: Path, make_test_settings
) -> None:
    db_file = tmp_path / "explore_test.db"
    _migrate_temp_db(db_file)
    settings = make_test_settings(
        database_url=f"sqlite+aiosqlite:///{db_file.as_posix()}",
        places_provider="local_fixture",
    )
    app = create_app(settings_override=settings)
    try:
        transport = ASGITransport(app=app)
        async with AsyncClient(
            transport=transport, base_url="http://testserver"
        ) as client:
            payload = {
                "current_location": {"latitude": 10.0, "longitude": 76.0},
                "radius_meters": 3000,
                "local_hour": 9,
            }
            res1 = await client.post(
                "/api/v1/recommendations/explore",
                json=payload,
                headers={"X-RouteWise-Client-Id": "explore-user"},
            )
            assert res1.status_code == 200
            data1 = res1.json()
            assert data1["mode"] == "explore"
            assert data1["limited_mode"] is False
            assert len(data1["recommendations"]) >= 1
            first_id = data1["recommendations"][0]["place"]["place_id"]

            # Second request in same geohash cell should hit TTL cache
            res2 = await client.post(
                "/api/v1/recommendations/explore",
                json=payload,
                headers={"X-RouteWise-Client-Id": "explore-user"},
            )
            assert res2.status_code == 200
            assert app.state.cache.stats()["hits"] >= 1

            # Dismiss first place -> suppressed in next feed
            fb_dismiss = await client.post(
                "/api/v1/feedback/recommendations",
                json={
                    "place_id": first_id,
                    "category": "cafe",
                    "action": "dismissed",
                },
                headers={"X-RouteWise-Client-Id": "explore-user"},
            )
            assert fb_dismiss.status_code == 200

            res3 = await client.post(
                "/api/v1/recommendations/more",
                json={**payload, "previously_shown_place_ids": [first_id]},
                headers={"X-RouteWise-Client-Id": "explore-user"},
            )
            assert res3.status_code == 200
            returned_ids = [
                item["place"]["place_id"] for item in res3.json()["recommendations"]
            ]
            assert first_id not in returned_ids

            # Save a place and list saved places
            fb_save = await client.post(
                "/api/v1/feedback/recommendations",
                json={
                    "place_id": "fixture:fuel:1",
                    "category": "fuel",
                    "action": "saved",
                    "collection": "want_to_try",
                    "user_note": "Good highway stop",
                },
                headers={"X-RouteWise-Client-Id": "explore-user"},
            )
            assert fb_save.status_code == 200

            saved_res = await client.get(
                "/api/v1/saved-places",
                headers={"X-RouteWise-Client-Id": "explore-user"},
            )
            assert saved_res.status_code == 200
            saved = saved_res.json()
            assert len(saved) == 1
            assert saved[0]["place_id"] == "fixture:fuel:1"
            assert saved[0]["collection"] == "want_to_try"

            # Clear dismissed restores dismissed place
            clear_res = await client.delete(
                "/api/v1/feedback/dismissed",
                headers={"X-RouteWise-Client-Id": "explore-user"},
            )
            assert clear_res.status_code == 200
    finally:
        await app.state.engine.dispose()


async def test_explore_limited_mode_on_quota_and_missing_api_key(
    tmp_path: Path, make_test_settings
) -> None:
    db_file = tmp_path / "quota_test.db"
    _migrate_temp_db(db_file)
    settings = make_test_settings(
        database_url=f"sqlite+aiosqlite:///{db_file.as_posix()}",
        places_provider="geoapify",
        geoapify_api_key=None,
        guest_daily_explore_limit=1,
        allow_debug_quota_override=True,
    )
    app = create_app(settings_override=settings)
    try:
        transport = ASGITransport(app=app)
        async with AsyncClient(
            transport=transport, base_url="http://testserver"
        ) as client:
            # Missing Geoapify key -> graceful limited_mode, no crash, no fake places
            res1 = await client.post(
                "/api/v1/recommendations/explore",
                json={"current_location": {"latitude": 10.0, "longitude": 76.0}},
                headers={"X-RouteWise-Client-Id": "quota-user"},
            )
            assert res1.status_code == 200
            assert res1.json()["limited_mode"] is True
            assert res1.json()["limited_reason"] == "provider_not_configured"
            assert res1.json()["recommendations"] == []

            # Second distinct location hits guest_daily_explore_limit=1
            res2 = await client.post(
                "/api/v1/recommendations/explore",
                json={"current_location": {"latitude": 11.0, "longitude": 77.0}},
                headers={"X-RouteWise-Client-Id": "quota-user"},
            )
            assert res2.status_code == 200
            assert res2.json()["limited_mode"] is True
            assert res2.json()["limited_reason"] == "user_quota"

            # With dev override header in dev+debug, quota is bypassed (hits provider_not_configured instead)
            res3 = await client.post(
                "/api/v1/recommendations/explore",
                json={"current_location": {"latitude": 12.0, "longitude": 78.0}},
                headers={
                    "X-RouteWise-Client-Id": "quota-user",
                    DEBUG_QUOTA_OVERRIDE_HEADER: "true",
                },
            )
            assert res3.status_code == 200
            assert res3.json()["limited_reason"] == "provider_not_configured"
    finally:
        await app.state.engine.dispose()
