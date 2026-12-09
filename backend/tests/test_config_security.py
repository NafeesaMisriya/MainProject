"""Security, secret masking, log redaction, and dev-only flag tests."""

from pathlib import Path

import pytest
from app.core.config import Settings
from app.core.logging import redact_sensitive_text
from pydantic import SecretStr, ValidationError

REPO_ROOT = Path(__file__).resolve().parents[2]


def test_secret_str_not_exposed_in_repr() -> None:
    s = Settings(
        geoapify_api_key=SecretStr("my-private-geo-key"),
        ors_api_key=SecretStr("my-private-ors-key"),
    )
    rendered = repr(s)
    assert "my-private-geo-key" not in rendered
    assert "my-private-ors-key" not in rendered


def test_overpass_and_debug_override_blocked_outside_development() -> None:
    prod = Settings(
        app_env="production",
        database_url="postgresql://u:p@ep-test.neon.tech/neondb?sslmode=require",
        enable_overpass_dev_fallback=True,
        allow_debug_quota_override=True,
    )
    assert prod.is_dev is False
    assert prod.overpass_allowed is False
    assert prod.debug_quota_override_allowed is False


def test_production_rejects_sqlite_or_invalid_database_url() -> None:
    with pytest.raises(ValidationError, match="PostgreSQL DATABASE_URL"):
        Settings(app_env="production")

    with pytest.raises(ValidationError, match="PostgreSQL DATABASE_URL"):
        Settings(
            app_env="production",
            database_url="sqlite+aiosqlite:///./routewise.db",
        )


def test_google_adapter_disabled_by_default() -> None:
    s = Settings()
    assert s.enable_google_adapter is False


def test_log_redaction_strips_tokens_and_precise_coordinates() -> None:
    raw = (
        "GET https://api.geoapify.com/v2/places?apiKey=abc123xyz "
        "Authorization: Bearer eyJhbGciOiJIUzI1NiJ9.payload.sig "
        "latitude=10.060123 longitude=76.628912 pair 9.93123,76.26731"
    )
    cleaned = redact_sensitive_text(raw)
    assert "abc123xyz" not in cleaned
    assert "eyJhbGciOiJIUzI1NiJ9" not in cleaned
    assert "10.060123" not in cleaned
    assert "76.628912" not in cleaned
    assert "9.93123" not in cleaned
    assert "76.26731" not in cleaned
    assert "[REDACTED_SECRET]" in cleaned
    assert "[REDACTED_COORD]" in cleaned


def test_render_blueprint_and_prod_configs_never_use_local_fixtures_or_render_db() -> None:
    render_yaml = (REPO_ROOT / "render.yaml").read_text(encoding="utf-8")
    assert "rootDir: backend" in render_yaml
    assert "plan: free" in render_yaml
    assert "healthCheckPath: /api/v1/health" in render_yaml
    assert "uvicorn app.main:app --host 0.0.0.0 --port $PORT" in render_yaml
    assert "\ndatabases:" not in render_yaml
    assert "local_fixture" not in render_yaml.lower()
    for secret_key in ("DATABASE_URL", "GEOAPIFY_API_KEY", "ORS_API_KEY", "FIREBASE_PROJECT_ID"):
        assert f"key: {secret_key}" in render_yaml

    oracle_env = (REPO_ROOT / "deploy" / "oracle-vm" / ".env.production.example").read_text(
        encoding="utf-8"
    )
    assert "local_fixture" not in oracle_env.lower()

