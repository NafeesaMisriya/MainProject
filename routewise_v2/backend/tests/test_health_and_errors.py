"""Integration tests for /v1/health, request-ID middleware, and structured errors."""

from __future__ import annotations

from pathlib import Path

import pytest
from httpx import ASGITransport, AsyncClient
from pydantic import SecretStr

from app.core.config import Settings
from app.core.errors import QuotaExceededError
from app.main import create_app


@pytest.mark.asyncio
async def test_health_endpoint_ok_and_masks_secrets(tmp_path: Path) -> None:
    db_file = tmp_path / "health_test.db"
    cfg = Settings(
        _env_file=None,
        app_env="test",
        database_url=f"sqlite+aiosqlite:///{db_file.as_posix()}",
        google_maps_backend_api_key=SecretStr("AIzaSyDummySecretNotExposed"),
    )
    application = create_app(settings_override=cfg)

    async with AsyncClient(
        transport=ASGITransport(app=application), base_url="http://testserver"
    ) as client:
        res = await client.get("/v1/health")
        assert res.status_code == 200
        assert "X-Request-ID" in res.headers
        body = res.json()
        assert body["status"] == "ok"
        assert body["database"] == "ok"
        assert body["database_engine"] == "sqlite"
        assert body["google_maps_configured"] is True
        assert body["google_navigation_sdk_enabled"] is False
        assert "AIzaSyDummySecretNotExposed" not in res.text

    await application.state.engine.dispose()


@pytest.mark.asyncio
async def test_health_returns_503_when_database_fails() -> None:
    cfg = Settings(
        _env_file=None,
        app_env="test",
        database_url="sqlite+aiosqlite:///:memory:",
    )
    application = create_app(settings_override=cfg)

    class _BrokenSessionFactory:
        def __call__(self):
            raise RuntimeError("DB unreachable")

    application.state.session_factory = _BrokenSessionFactory()

    async with AsyncClient(
        transport=ASGITransport(app=application), base_url="http://testserver"
    ) as client:
        res = await client.get("/v1/health")
        assert res.status_code == 503
        body = res.json()
        assert body["status"] == "degraded"
        assert body["database"] == "unavailable"

    await application.state.engine.dispose()


@pytest.mark.asyncio
async def test_structured_error_envelope_for_app_error_and_404() -> None:
    cfg = Settings(
        _env_file=None,
        app_env="test",
        database_url="sqlite+aiosqlite:///:memory:",
    )
    application = create_app(settings_override=cfg)

    @application.get("/v1/_test-quota-error")
    async def _raise_quota() -> None:
        raise QuotaExceededError("Daily Places budget reached.", details={"sku": "places_pro"})

    async with AsyncClient(
        transport=ASGITransport(app=application), base_url="http://testserver"
    ) as client:
        res_404 = await client.get("/v1/does-not-exist")
        assert res_404.status_code == 404
        assert res_404.json()["error_code"] == "http_404"
        assert res_404.json()["request_id"] == res_404.headers["X-Request-ID"]

        res_429 = await client.get("/v1/_test-quota-error")
        assert res_429.status_code == 429
        err = res_429.json()
        assert err["error_code"] == "quota_exceeded"
        assert err["details"] == {"sku": "places_pro"}
        assert err["request_id"] == res_429.headers["X-Request-ID"]

    await application.state.engine.dispose()
