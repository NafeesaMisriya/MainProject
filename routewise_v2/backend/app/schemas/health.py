"""Pydantic schemas for health and service diagnostics."""

from typing import Literal

from pydantic import BaseModel


class HealthResponse(BaseModel):
    """Public liveness and database connectivity response (zero secret exposure)."""

    status: Literal["ok", "degraded"]
    app_name: str
    version: str
    environment: str
    database: Literal["ok", "unavailable"]
    database_engine: str
    google_maps_configured: bool
    google_navigation_sdk_enabled: bool
