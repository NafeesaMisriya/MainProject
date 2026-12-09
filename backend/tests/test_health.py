"""Tests for /api/v1/health endpoint."""

from app.main import create_app
from httpx import ASGITransport, AsyncClient
from pydantic import SecretStr


async def test_health_endpoint_ok_and_no_secret_leak(make_test_settings) -> None:
    secret_val = "super-secret-geoapify-key-12345"
    settings = make_test_settings(
        geoapify_api_key=SecretStr(secret_val),
        ors_api_key=SecretStr("super-secret-ors-key-67890"),
    )
    app = create_app(settings_override=settings)
    try:
        transport = ASGITransport(app=app)
        async with AsyncClient(
            transport=transport, base_url="http://testserver"
        ) as client:
            resp = await client.get("/api/v1/health")
            assert resp.status_code == 200
            body_text = resp.text
            assert secret_val not in body_text
            assert "super-secret-ors-key-67890" not in body_text
            data = resp.json()
            assert data["status"] == "ok"
            assert data["database"] == "ok"
            assert data["database_engine"] == "sqlite"
            assert data["app"] == "RouteWise"
            assert data["flags"]["google_adapter_enabled"] is False
            assert data["flags"]["overpass_dev_fallback_enabled"] is False
            assert data["flags"]["debug_quota_override_enabled"] is True
            assert data["providers"]["places"]["name"] == "local_fixture"
    finally:
        await app.state.engine.dispose()


async def test_root_health_endpoint(async_client: AsyncClient) -> None:
    resp = await async_client.get("/health")
    assert resp.status_code == 200
    assert resp.json()["status"] == "ok"


async def test_health_runs_cleanly_without_any_real_api_keys(
    make_test_settings,
) -> None:
    settings = make_test_settings(
        places_provider="geoapify",
        routing_provider="ors",
        geocoding_provider="geoapify",
        geoapify_api_key=None,
        ors_api_key=None,
    )
    app = create_app(settings_override=settings)
    try:
        transport = ASGITransport(app=app)
        async with AsyncClient(
            transport=transport, base_url="http://testserver"
        ) as client:
            resp = await client.get("/api/v1/health")
            assert resp.status_code == 200
            data = resp.json()
            assert data["status"] == "ok"
            assert data["database"] == "ok"
            assert data["providers"]["places"]["api_key_configured"] is False
            assert data["providers"]["routing"]["api_key_configured"] is False
            assert data["providers"]["geocoding"]["api_key_configured"] is False
    finally:
        await app.state.engine.dispose()


async def test_health_reports_degraded_on_database_error(make_test_settings) -> None:
    app = create_app(settings_override=make_test_settings())

    class _BrokenSessionCtx:
        async def __aenter__(self):
            raise RuntimeError("simulated db outage")

        async def __aexit__(self, exc_type, exc, tb) -> None:
            return None

    app.state.session_factory = lambda: _BrokenSessionCtx()
    try:
        transport = ASGITransport(app=app)
        async with AsyncClient(
            transport=transport, base_url="http://testserver"
        ) as client:
            resp = await client.get("/api/v1/health")
            assert resp.status_code == 200
            data = resp.json()
            assert data["status"] == "degraded"
            assert data["database"] == "error"
    finally:
        await app.state.engine.dispose()

