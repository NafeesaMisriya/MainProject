"""Health-check endpoint probing live database connectivity."""

from __future__ import annotations

from fastapi import APIRouter, Request, status
from fastapi.responses import JSONResponse

from app.core.database import check_database_health, database_engine_label
from app.schemas.health import HealthResponse

router = APIRouter(tags=["health"])


@router.get("/health", response_model=HealthResponse)
async def get_health(request: Request) -> HealthResponse | JSONResponse:
    """Return service liveness, live DB probe status, and safe config flags."""
    settings = request.app.state.settings
    db_ok = await check_database_health(request.app.state.session_factory)
    payload = HealthResponse(
        status="ok" if db_ok else "degraded",
        app_name=settings.app_name,
        version=settings.app_version,
        environment=settings.app_env,
        database="ok" if db_ok else "unavailable",
        database_engine=database_engine_label(settings.async_database_url),
        google_maps_configured=settings.google_maps_configured,
        google_navigation_sdk_enabled=settings.google_navigation_sdk_enabled,
    )
    if not db_ok:
        return JSONResponse(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            content=payload.model_dump(),
        )
    return payload
