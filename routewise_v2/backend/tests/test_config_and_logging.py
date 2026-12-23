"""Unit tests for typed Settings, PostgreSQL URL normalization, and secret log redaction."""

from __future__ import annotations

import json
import logging

import pytest
from pydantic import SecretStr, ValidationError

from app.core.config import Settings
from app.core.database import build_engine_kwargs, database_engine_label
from app.core.logging import JsonLogFormatter, redact_text


def test_dev_settings_allow_sqlite_and_disable_optional_features() -> None:
    cfg = Settings(
        _env_file=None,
        app_env="development",
        database_url="sqlite+aiosqlite:///./local.db",
    )
    assert cfg.is_dev is True
    assert cfg.google_navigation_sdk_enabled is False
    assert cfg.feature_voice_llm_fallback is False
    assert cfg.feature_hands_free_voice is False
    assert cfg.feature_youtube_connector is False
    assert cfg.derived_interest_retention_days == 180
    assert cfg.raw_import_retention_days == 0
    assert cfg.sync_database_url == "sqlite:///./local.db"


def test_production_forbids_sqlite_fallback() -> None:
    with pytest.raises(ValidationError, match="PostgreSQL DATABASE_URL"):
        Settings(
            _env_file=None,
            app_env="production",
            database_url="sqlite+aiosqlite:///./routewise_v2.db",
        )


def test_postgres_url_normalization_and_neon_pgbouncer_options() -> None:
    cfg = Settings(
        _env_file=None,
        app_env="production",
        database_url="postgres://user:pass@ep-demo-pooler.us-east-2.aws.neon.tech/routewise_v2",
    )
    assert cfg.async_database_url.startswith("postgresql+psycopg://")
    assert cfg.sync_database_url.startswith("postgresql+psycopg://")
    assert database_engine_label(cfg.async_database_url) == "postgresql"

    kwargs = build_engine_kwargs(cfg.async_database_url)
    assert kwargs["pool_pre_ping"] is True
    connect_args = kwargs["connect_args"]
    assert isinstance(connect_args, dict)
    assert connect_args["prepare_threshold"] is None
    assert connect_args["sslmode"] == "require"


def test_secret_str_and_json_log_redaction() -> None:
    cfg = Settings(
        _env_file=None,
        google_maps_backend_api_key=SecretStr("AIzaSyFakeTestKey1234567890"),
    )
    assert cfg.google_maps_configured is True
    assert "AIzaSyFakeTestKey1234567890" not in repr(cfg)

    scrubbed = redact_text(
        "Authorization: Bearer eyJabc.def.ghi key=supersecret AIzaSyFakeTestKey1234567890"
    )
    assert "eyJabc.def.ghi" not in scrubbed
    assert "supersecret" not in scrubbed
    assert "AIzaSyFakeTestKey1234567890" not in scrubbed

    formatter = JsonLogFormatter()
    record = logging.LogRecord(
        name="test",
        level=logging.INFO,
        pathname=__file__,
        lineno=1,
        msg="Failed calling with key=my_secret_value",
        args=(),
        exc_info=None,
    )
    record.extra_fields = {
        "x-goog-api-key": "AIzaSyFakeTestKey1234567890",
        "authorization": "Bearer secret_jwt",
        "safe_field": "ok",
    }
    parsed = json.loads(formatter.format(record))
    assert parsed["x-goog-api-key"] == "[REDACTED]"
    assert parsed["authorization"] == "[REDACTED]"
    assert parsed["safe_field"] == "ok"
    assert "my_secret_value" not in parsed["message"]
