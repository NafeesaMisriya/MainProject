"""Tests for centralized FastAPI exception handlers and structured JSON logging."""

import json
import logging

from app.core.logging import JsonFormatter
from app.main import create_app
from app.services.providers.base import (
    ProviderConfigError,
    ProviderDisabledError,
    ProviderQuotaExceededError,
    ProviderUnavailableError,
)
from fastapi import Query
from httpx import ASGITransport, AsyncClient
from sqlalchemy.exc import OperationalError


async def test_centralized_exception_handlers_return_typed_errors(
    make_test_settings,
) -> None:
    app = create_app(settings_override=make_test_settings())

    @app.get("/_test/config-error")
    async def _raise_config() -> None:
        raise ProviderConfigError("GEOAPIFY_API_KEY missing")

    @app.get("/_test/disabled-error")
    async def _raise_disabled() -> None:
        raise ProviderDisabledError("Overpass disabled in prod")

    @app.get("/_test/quota-error")
    async def _raise_quota() -> None:
        raise ProviderQuotaExceededError("Daily limit exceeded")

    @app.get("/_test/unavailable-error")
    async def _raise_unavailable() -> None:
        raise ProviderUnavailableError("Upstream timeout")

    @app.get("/_test/db-error")
    async def _raise_db() -> None:
        raise OperationalError("SELECT * FROM users", {}, Exception("locked"))

    @app.get("/_test/unhandled-error")
    async def _raise_unhandled() -> None:
        raise RuntimeError("sensitive internal traceback detail")

    @app.get("/_test/validate")
    async def _validate(limit: int = Query(ge=1, le=50)) -> dict[str, int]:
        return {"limit": limit}

    try:
        transport = ASGITransport(app=app, raise_app_exceptions=False)
        async with AsyncClient(
            transport=transport, base_url="http://testserver"
        ) as client:
            r1 = await client.get("/_test/config-error")
            assert r1.status_code == 503
            assert r1.json()["reason"] == "provider_not_configured"
            assert "X-Request-ID" in r1.headers

            r2 = await client.get("/_test/disabled-error")
            assert r2.status_code == 403
            assert r2.json()["reason"] == "provider_disabled"

            r3 = await client.get("/_test/quota-error")
            assert r3.status_code == 429
            assert r3.json()["reason"] == "provider_quota"
            assert r3.json()["retry_after_seconds"] == 60
            assert r3.headers.get("Retry-After") == "60"

            r4 = await client.get("/_test/unavailable-error")
            assert r4.status_code == 502
            assert r4.json()["reason"] == "provider_unavailable"

            r5 = await client.get("/_test/db-error")
            assert r5.status_code == 503
            assert r5.json()["reason"] == "database_error"
            assert "SELECT * FROM users" not in r5.text

            r6 = await client.get("/_test/unhandled-error")
            assert r6.status_code == 500
            assert r6.json()["reason"] == "internal_error"
            assert "sensitive internal traceback detail" not in r6.text

            r7 = await client.get("/_test/validate?limit=999")
            assert r7.status_code == 422
            assert r7.json()["reason"] == "validation_error"
            assert "limit" in r7.json()["detail"]
    finally:
        await app.state.engine.dispose()


def test_json_formatter_emits_valid_redacted_json() -> None:
    formatter = JsonFormatter()
    record = logging.LogRecord(
        name="routewise.http",
        level=logging.INFO,
        pathname=__file__,
        lineno=1,
        msg="Upstream call apiKey=secret123 lat=10.060123",
        args=(),
        exc_info=None,
    )
    record.request_id = "req-1"
    record.method = "GET"
    record.path = "/api/v1/health"
    record.status_code = 200
    record.duration_ms = 3.21

    rendered = formatter.format(record)
    parsed = json.loads(rendered)
    assert parsed["level"] == "INFO"
    assert parsed["request_id"] == "req-1"
    assert parsed["status_code"] == 200
    assert "secret123" not in rendered
    assert "10.060123" not in rendered
    assert "[REDACTED_SECRET]" in parsed["message"]
    assert "[REDACTED_COORD]" in parsed["message"]
