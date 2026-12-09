"""Common geographic, health, and error Pydantic schemas."""

from typing import Any

from pydantic import BaseModel, Field


class GeoPoint(BaseModel):
    """Validated WGS84 latitude/longitude pair."""

    latitude: float = Field(ge=-90.0, le=90.0)
    longitude: float = Field(ge=-180.0, le=180.0)


class ProviderHealthInfo(BaseModel):
    """Non-secret provider status for /health."""

    name: str
    api_key_configured: bool
    enabled: bool = True


class HealthResponse(BaseModel):
    """Response contract for GET /api/v1/health."""

    status: str
    app: str
    version: str
    environment: str
    database: str
    database_engine: str = "sqlite"
    providers: dict[str, ProviderHealthInfo]
    flags: dict[str, bool]
    cache_stats: dict[str, Any]
    budget_snapshot: dict[str, Any]


class ErrorResponse(BaseModel):
    """Standardized error payload."""

    detail: str
    reason: str | None = None
    retry_after_seconds: int | None = None

