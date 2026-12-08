"""Structured JSON logging with redaction of tokens, API keys, and precise coordinates."""

import json
import logging
import re
from datetime import UTC, datetime

_TOKEN_PATTERN = re.compile(
    r"(?i)(?:authorization\s*[=:]\s*(?:bearer\s+)?\S+|bearer\s+\S+|(?:api[_-]?key|token)\s*[=:]\s*[^\s,;\"']+)"
)
_QUERY_KEY_PATTERN = re.compile(r"(?i)([?&](?:apiKey|api_key|key|token)=)([^&\s]+)")
_COORD_KV_PATTERN = re.compile(
    r"(?i)\b(lat(?:itude)?|lon(?:gitude)?|lng)\s*([=:])\s*(-?\d+\.\d{3,})"
)
_COORD_PAIR_PATTERN = re.compile(r"\b(-?\d{1,3}\.\d{4,})\s*,\s*(-?\d{1,3}\.\d{4,})\b")

_STRUCTURED_FIELDS = ("request_id", "method", "path", "status_code", "duration_ms", "reason")


def redact_sensitive_text(text: str) -> str:
    """Redact credentials and precise coordinates (>2 decimal places) from log text."""
    redacted = _TOKEN_PATTERN.sub("[REDACTED_SECRET]", text)
    redacted = _QUERY_KEY_PATTERN.sub(r"\1[REDACTED_SECRET]", redacted)
    redacted = _COORD_KV_PATTERN.sub(r"\1\2[REDACTED_COORD]", redacted)
    redacted = _COORD_PAIR_PATTERN.sub("[REDACTED_COORD],[REDACTED_COORD]", redacted)
    return redacted


class RedactingFilter(logging.Filter):
    """Logging filter that strips tokens and precise coordinates before emission."""

    def filter(self, record: logging.LogRecord) -> bool:
        message = record.getMessage()
        clean = redact_sensitive_text(message)
        if clean != message:
            record.msg = clean
            record.args = ()
        for field in _STRUCTURED_FIELDS:
            val = getattr(record, field, None)
            if isinstance(val, str):
                setattr(record, field, redact_sensitive_text(val))
        return True


class JsonFormatter(logging.Formatter):
    """Single-line JSON log formatter preserving redacted structured fields."""

    def format(self, record: logging.LogRecord) -> str:
        payload: dict[str, object] = {
            "timestamp": datetime.now(UTC).isoformat(),
            "level": record.levelname,
            "logger": record.name,
            "message": redact_sensitive_text(record.getMessage()),
        }
        for field in _STRUCTURED_FIELDS:
            value = getattr(record, field, None)
            if value is not None:
                payload[field] = (
                    redact_sensitive_text(value) if isinstance(value, str) else value
                )
        return json.dumps(payload, ensure_ascii=False)


def configure_logging(level: str = "INFO") -> None:
    """Configure root and app loggers with JsonFormatter and RedactingFilter."""
    numeric_level = getattr(logging, level.upper(), logging.INFO)
    root_logger = logging.getLogger()
    root_logger.setLevel(numeric_level)

    if not root_logger.handlers:
        handler = logging.StreamHandler()
        root_logger.addHandler(handler)

    formatter = JsonFormatter()
    redacting_filter = RedactingFilter()
    for handler in root_logger.handlers:
        handler.setFormatter(formatter)
        if not any(isinstance(f, RedactingFilter) for f in handler.filters):
            handler.addFilter(redacting_filter)

    app_logger = logging.getLogger("routewise")
    app_logger.setLevel(numeric_level)
    if not any(isinstance(f, RedactingFilter) for f in app_logger.filters):
        app_logger.addFilter(redacting_filter)
