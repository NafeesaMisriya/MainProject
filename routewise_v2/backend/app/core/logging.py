"""Structured JSON logging with automatic secret and credential redaction."""

from __future__ import annotations

import json
import logging
import re
from datetime import UTC, datetime
from typing import Any

_SECRET_PATTERNS: tuple[tuple[re.Pattern[str], str], ...] = (
    (re.compile(r"(Bearer\s+)[A-Za-z0-9\-._~+/]+=*", re.IGNORECASE), r"\1[REDACTED]"),
    (re.compile(r"(AIza[0-9A-Za-z\-_]{10,})"), "[REDACTED_GOOGLE_KEY]"),
    (
        re.compile(
            r"((?:\bkey|api[_-]?key|token|password|secret|x-goog-api-key)\s*[=:]\s*)([^\s&,\"']+)",
            re.IGNORECASE,
        ),
        r"\1[REDACTED]",
    ),
)

_SENSITIVE_FIELD_NAMES = frozenset(
    {
        "authorization",
        "api_key",
        "apikey",
        "x-goog-api-key",
        "google_maps_backend_api_key",
        "token",
        "access_token",
        "refresh_token",
        "password",
        "secret",
        "token_encryption_key",
        "database_url",
    }
)


def redact_text(value: str) -> str:
    """Scrub known API keys, Bearer tokens, and key=value secrets from log strings."""
    cleaned = value
    for pattern, replacement in _SECRET_PATTERNS:
        cleaned = pattern.sub(replacement, cleaned)
    return cleaned


def _redact_mapping(data: dict[str, Any]) -> dict[str, Any]:
    sanitized: dict[str, Any] = {}
    for key, val in data.items():
        if key.strip().lower() in _SENSITIVE_FIELD_NAMES:
            sanitized[key] = "[REDACTED]"
        elif isinstance(val, str):
            sanitized[key] = redact_text(val)
        elif isinstance(val, dict):
            sanitized[key] = _redact_mapping(val)
        else:
            sanitized[key] = val
    return sanitized


class JsonLogFormatter(logging.Formatter):
    """Compact JSON formatter safe for production log aggregation."""

    def format(self, record: logging.LogRecord) -> str:
        payload: dict[str, Any] = {
            "timestamp": datetime.now(UTC).isoformat(),
            "level": record.levelname,
            "logger": record.name,
            "message": redact_text(record.getMessage()),
        }
        extra_fields = getattr(record, "extra_fields", None)
        if isinstance(extra_fields, dict):
            payload.update(_redact_mapping(extra_fields))
        if record.exc_info:
            payload["exception"] = redact_text(self.formatException(record.exc_info))
        return json.dumps(payload, default=str)


def configure_logging(level_name: str = "INFO") -> None:
    """Configure root logging with JSON output and secret redaction."""
    level = getattr(logging, level_name.strip().upper(), logging.INFO)
    handler = logging.StreamHandler()
    handler.setFormatter(JsonLogFormatter())
    root = logging.getLogger()
    root.handlers.clear()
    root.addHandler(handler)
    root.setLevel(level)
