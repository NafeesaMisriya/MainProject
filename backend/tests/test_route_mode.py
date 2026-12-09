"""Tests for Destination Mode: geocoding, corridor sampling, detour calculation, and route API."""

from pathlib import Path

from alembic import command
from alembic.config import Config
from app.main import create_app
from app.schemas.common import GeoPoint
from app.services.route_service import sample_corridor_points
from httpx import ASGITransport, AsyncClient

BACKEND_DIR = Path(__file__).resolve().parents[1]


def _migrate_temp_db(db_file: Path) -> None:
    cfg = Config(str(BACKEND_DIR / "alembic.ini"))
    cfg.set_main_option("script_location", str(BACKEND_DIR / "migrations"))
    cfg.set_main_option("sqlalchemy.url", f"sqlite:///{db_file.as_posix()}")
    command.upgrade(cfg, "head")


def test_sample_corridor_points_bounds_sample_count() -> None:
    polyline = [GeoPoint(latitude=10.0 + i * 0.01, longitude=76.0 + i * 0.01) for i in range(25)]
    sampled = sample_corridor_points(polyline, max_samples=5)
    assert len(sampled) == 5
    # Samples should be monotonically spaced along the route
    assert sampled[0].latitude < sampled[-1].latitude


async def test_geocoding_search_validates_min_length_and_caches(
    tmp_path: Path, make_test_settings
) -> None:
    db_file = tmp_path / "geo_test.db"
    _migrate_temp_db(db_file)
    settings = make_test_settings(
        database_url=f"sqlite+aiosqlite:///{db_file.as_posix()}",
        geocoding_provider="local_fixture",
    )
    app = create_app(settings_override=settings)
    try:
        transport = ASGITransport(app=app)
        async with AsyncClient(
            transport=transport, base_url="http://testserver"
        ) as client:
            # Less than 3 chars rejected with 422
            too_short = await client.get("/api/v1/geocoding/search?q=ab")
            assert too_short.status_code == 422

            res1 = await client.get(
                "/api/v1/geocoding/search?q=Munnar&lat=10.0&lng=76.0",
                headers={"X-RouteWise-Client-Id": "geo-user"},
            )
            assert res1.status_code == 200
            items = res1.json()
            assert len(items) == 1
            assert "Munnar" in items[0]["name"]

            # Second identical search hits TTL cache
            res2 = await client.get(
                "/api/v1/geocoding/search?q=Munnar&lat=10.0&lng=76.0",
                headers={"X-RouteWise-Client-Id": "geo-user"},
            )
            assert res2.status_code == 200
            assert app.state.cache.stats()["hits"] >= 1
    finally:
        await app.state.engine.dispose()


async def test_route_recommendations_compute_route_corridor_and_detours(
    tmp_path: Path, make_test_settings
) -> None:
    db_file = tmp_path / "route_test.db"
    _migrate_temp_db(db_file)
    settings = make_test_settings(
        database_url=f"sqlite+aiosqlite:///{db_file.as_posix()}",
        places_provider="local_fixture",
        routing_provider="local_fixture",
        geocoding_provider="local_fixture",
    )
    app = create_app(settings_override=settings)
    try:
        transport = ASGITransport(app=app)
        async with AsyncClient(
            transport=transport, base_url="http://testserver"
        ) as client:
            payload = {
                "current_location": {"latitude": 10.0, "longitude": 76.0},
                "destination": {"latitude": 10.05, "longitude": 76.05},
                "max_detour_minutes": 15,
                "local_hour": 10,
            }
            res = await client.post(
                "/api/v1/recommendations/route",
                json=payload,
                headers={"X-RouteWise-Client-Id": "route-user"},
            )
            assert res.status_code == 200
            data = res.json()
            assert data["mode"] == "destination"
            assert data["limited_mode"] is False
            assert data["route"] is not None
            assert data["route"]["is_advisory"] is True
            assert data["route"]["distance_meters"] > 0
            assert len(data["recommendations"]) >= 1
            # Top candidates receive real routing detour estimates
            first = data["recommendations"][0]
            assert first["detour_minutes"] is not None
            assert first["detour_distance_meters"] is not None
            assert first["place"]["rating"] is None

            # Focused category refinement along route
            res_focused = await client.post(
                "/api/v1/recommendations/route",
                json={**payload, "focus_category": "fuel"},
                headers={"X-RouteWise-Client-Id": "route-user"},
            )
            assert res_focused.status_code == 200
            for item in res_focused.json()["recommendations"]:
                assert item["place"]["category"] == "fuel"
    finally:
        await app.state.engine.dispose()


async def test_route_recommendations_limited_mode_when_routing_unconfigured(
    tmp_path: Path, make_test_settings
) -> None:
    db_file = tmp_path / "route_unconf.db"
    _migrate_temp_db(db_file)
    settings = make_test_settings(
        database_url=f"sqlite+aiosqlite:///{db_file.as_posix()}",
        routing_provider="ors",
        ors_api_key=None,
    )
    app = create_app(settings_override=settings)
    try:
        transport = ASGITransport(app=app)
        async with AsyncClient(
            transport=transport, base_url="http://testserver"
        ) as client:
            res = await client.post(
                "/api/v1/recommendations/route",
                json={
                    "current_location": {"latitude": 10.0, "longitude": 76.0},
                    "destination": {"latitude": 10.05, "longitude": 76.05},
                },
            )
            assert res.status_code == 200
            data = res.json()
            assert data["limited_mode"] is True
            assert data["limited_reason"] == "provider_not_configured"
            assert data["route"] is None
    finally:
        await app.state.engine.dispose()
