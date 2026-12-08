"""Shared pytest fixtures for isolated RouteWise backend tests."""

from pathlib import Path

import pytest
from app.core.config import Settings
from app.main import create_app
from httpx import ASGITransport, AsyncClient


@pytest.fixture
def make_test_settings(tmp_path: Path):
    """Build isolated Settings backed by a fresh temp SQLite database."""

    def _factory(**overrides) -> Settings:
        db_file = tmp_path / "test_routewise.db"
        defaults = {
            "app_env": "development",
            "debug": True,
            "database_url": f"sqlite+aiosqlite:///{db_file.as_posix()}",
            "places_provider": "local_fixture",
            "routing_provider": "local_fixture",
            "geocoding_provider": "local_fixture",
            "enable_overpass_dev_fallback": False,
            "enable_google_adapter": False,
            "allow_debug_quota_override": True,
        }
        defaults.update(overrides)
        return Settings(**defaults)

    return _factory


@pytest.fixture
async def async_client(make_test_settings):
    """Yield an AsyncClient wired to an isolated FastAPI app."""
    settings = make_test_settings()
    app = create_app(settings_override=settings)
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://testserver") as client:
        yield client
    await app.state.engine.dispose()

