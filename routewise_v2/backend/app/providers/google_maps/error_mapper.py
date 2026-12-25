"""Structured error translation for Google Maps Platform HTTP responses."""

from __future__ import annotations

from typing import Any

import httpx

from app.core.errors import (
    AppError,
    ExternalProviderError,
    NotFoundError,
    QuotaExceededError,
)


def extract_google_error_info(response: httpx.Response) -> tuple[str, str]:
    """Return `(google_status, safe_message)` without exposing credentials."""
    try:
        payload: Any = response.json()
    except ValueError:
        payload = None

    if isinstance(payload, dict):
        err = payload.get("error")
        if isinstance(err, dict):
            g_status = str(err.get("status") or f"HTTP_{response.status_code}")
            g_message = str(err.get("message") or "Google Maps API request failed.")
            return g_status, g_message

    return f"HTTP_{response.status_code}", f"Google Maps API returned HTTP {response.status_code}."


def map_google_http_error(
    response: httpx.Response,
    *,
    service_name: str,
    operation: str,
) -> AppError:
    """Translate a non-2xx Google Maps API response into a typed RouteWise AppError."""
    g_status, g_message = extract_google_error_info(response)
    details = {
        "provider": service_name,
        "operation": operation,
        "http_status": response.status_code,
        "provider_status": g_status,
    }

    if response.status_code == 404 or g_status == "NOT_FOUND":
        return NotFoundError(f"Requested {service_name} resource was not found.")

    if response.status_code == 429 or g_status == "RESOURCE_EXHAUSTED":
        return QuotaExceededError(
            f"{service_name} quota or rate limit reached.",
            details=details,
        )

    if response.status_code in (401, 403) or g_status in {
        "PERMISSION_DENIED",
        "UNAUTHENTICATED",
    }:
        return ExternalProviderError(
            f"{service_name} operation '{operation}' is not authorized by the configured API key.",
            details={**details, "authorization_error": True},
        )

    if response.status_code == 400 or g_status == "INVALID_ARGUMENT":
        return AppError(
            f"Invalid request sent to {service_name}: {g_message}",
            error_code="invalid_provider_request",
            status_code=400,
            details=details,
        )

    return ExternalProviderError(
        f"{service_name} temporarily unavailable ({g_status}).",
        details=details,
    )
