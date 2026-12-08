"""Tests for GET/PUT /api/v1/preferences endpoints."""

from pathlib import Path

from alembic import command
from alembic.config import Config
from app.main import create_app
from app.schemas.preferences import DEFAULT_CATEGORIES
from httpx import ASGITransport, AsyncClient

BACKEND_DIR = Path(__file__).resolve().parents[1]


def _migrate_temp_db(db_file: Path) -> None:
    cfg = Config(str(BACKEND_DIR / "alembic.ini"))
    cfg.set_main_option("script_location", str(BACKEND_DIR / "migrations"))
    cfg.set_main_option("sqlalchemy.url", f"sqlite:///{db_file.as_posix()}")
    command.upgrade(cfg, "head")


async def test_preferences_defaults_upsert_and_persistence(
    tmp_path: Path, make_test_settings
) -> None:
    db_file = tmp_path / "prefs_test.db"
    _migrate_temp_db(db_file)
    settings = make_test_settings(
        database_url=f"sqlite+aiosqlite:///{db_file.as_posix()}"
    )
    app = create_app(settings_override=settings)
    try:
        transport = ASGITransport(app=app)
        async with AsyncClient(
            transport=transport, base_url="http://testserver"
        ) as client:
            # Missing preferences -> sensible defaults
            res_default = await client.get(
                "/api/v1/preferences",
                headers={"X-RouteWise-Client-Id": "device-a"},
            )
            assert res_default.status_code == 200
            body = res_default.json()
            assert body["categories"] == DEFAULT_CATEGORIES
            assert body["preferred_radius_meters"] == 3000
            assert body["voice_alerts_enabled"] is True

            # Upsert custom preferences
            updated_payload = {
                "categories": ["cafe", "scenic", "fuel"],
                "preferred_radius_meters": 5000,
                "price_preference": "moderate",
                "dietary_preferences": ["vegetarian"],
                "accessibility_needs": ["wheelchair"],
                "voice_alerts_enabled": False,
                "alert_frequency": "low",
            }
            res_put = await client.put(
                "/api/v1/preferences",
                json=updated_payload,
                headers={"X-RouteWise-Client-Id": "device-a"},
            )
            assert res_put.status_code == 200
            assert res_put.json()["categories"] == ["cafe", "scenic", "fuel"]
            assert res_put.json()["preferred_radius_meters"] == 5000
            assert res_put.json()["voice_alerts_enabled"] is False

            # Subsequent GET returns saved preferences for device-a
            res_get = await client.get(
                "/api/v1/preferences",
                headers={"X-RouteWise-Client-Id": "device-a"},
            )
            assert res_get.status_code == 200
            assert res_get.json() == res_put.json()

            # Different client ID still gets defaults
            res_other = await client.get(
                "/api/v1/preferences",
                headers={"X-RouteWise-Client-Id": "device-b"},
            )
            assert res_other.status_code == 200
            assert res_other.json()["categories"] == DEFAULT_CATEGORIES

            # Validation rejects out-of-range radius
            res_invalid = await client.put(
                "/api/v1/preferences",
                json={"preferred_radius_meters": 50},
            )
            assert res_invalid.status_code == 422
            assert res_invalid.json()["reason"] == "validation_error"
    finally:
        await app.state.engine.dispose()
