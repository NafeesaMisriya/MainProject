"""Health check endpoint verifying SQLite connectivity and non-secret provider status."""

from fastapi import APIRouter, Request
from sqlalchemy import text

from app.schemas.common import HealthResponse, ProviderHealthInfo

router = APIRouter(tags=["health"])


@router.get("/health", response_model=HealthResponse)
async def health_check(request: Request) -> HealthResponse:
    """Return service, database, provider, cache, and budget health without leaking secrets."""
    settings = request.app.state.settings
    session_factory = request.app.state.session_factory
    cache = request.app.state.cache
    budget = request.app.state.budget
    registry = request.app.state.providers

    db_status = "ok"
    try:
        async with session_factory() as session:
            await session.execute(text("SELECT 1"))
    except Exception:
        db_status = "error"

    geoapify_configured = bool(
        settings.geoapify_api_key and settings.geoapify_api_key.get_secret_value().strip()
    )
    ors_configured = bool(
        settings.ors_api_key and settings.ors_api_key.get_secret_value().strip()
    )

    def _is_key_configured(provider_name: str) -> bool:
        lower = provider_name.lower()
        if "geoapify" in lower:
            return geoapify_configured
        if "ors" in lower:
            return ors_configured
        return True

    providers_info = {
        "places": ProviderHealthInfo(
            name=registry.places.name,
            api_key_configured=_is_key_configured(registry.places.name),
            enabled=True,
        ),
        "routing": ProviderHealthInfo(
            name=registry.routing.name,
            api_key_configured=_is_key_configured(registry.routing.name),
            enabled=True,
        ),
        "geocoding": ProviderHealthInfo(
            name=registry.geocoding.name,
            api_key_configured=_is_key_configured(registry.geocoding.name),
            enabled=True,
        ),
    }

    overall_status = "ok" if db_status == "ok" else "degraded"
    db_engine_name = getattr(
        getattr(request.app.state, "engine", None), "dialect", None
    )
    database_engine = getattr(db_engine_name, "name", "unknown")

    return HealthResponse(
        status=overall_status,
        app=settings.app_name,
        version=settings.app_version,
        environment=settings.app_env,
        database=db_status,
        database_engine=database_engine,
        providers=providers_info,
        flags={
            "overpass_dev_fallback_enabled": settings.overpass_allowed,
            "google_adapter_enabled": settings.enable_google_adapter,
            "debug_quota_override_enabled": settings.debug_quota_override_allowed,
        },
        cache_stats=cache.stats(),
        budget_snapshot=budget.snapshot(),
    )

