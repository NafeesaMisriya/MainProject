"""Geocoding & destination autocomplete endpoint (debounced, min 3 chars, cached)."""

from fastapi import APIRouter, Header, HTTPException, Query, Request, status

from app.core.budget import (
    DEBUG_QUOTA_OVERRIDE_HEADER,
    resolve_debug_quota_override,
)
from app.schemas.common import GeoPoint
from app.schemas.place import GeocodeCandidate
from app.services.discovery_service import encode_geohash

router = APIRouter(prefix="/geocoding", tags=["geocoding"])

_DEFAULT_CLIENT_ID = "local-guest"


def _normalize_client_id(client_id: str | None) -> str:
    if not client_id:
        return _DEFAULT_CLIENT_ID
    cleaned = client_id.strip()[:120]
    return cleaned or _DEFAULT_CLIENT_ID


@router.get("/search", response_model=list[GeocodeCandidate])
async def search_destinations(
    request: Request,
    q: str = Query(min_length=3, max_length=120),
    lat: float | None = Query(default=None, ge=-90.0, le=90.0),
    lng: float | None = Query(default=None, ge=-180.0, le=180.0),
    limit: int = Query(default=5, ge=1, le=10),
    x_routewise_client_id: str | None = Header(default=None),
    x_routewise_debug_quota_override: str | None = Header(
        default=None, alias=DEBUG_QUOTA_OVERRIDE_HEADER
    ),
) -> list[GeocodeCandidate]:
    """Resolve destination query via configured GeocodingProvider with TTL caching."""
    cleaned = q.strip()
    if len(cleaned) < 3:
        return []

    bias = GeoPoint(latitude=lat, longitude=lng) if (lat is not None and lng is not None) else None
    bias_key = (
        encode_geohash(bias.latitude, bias.longitude, precision=4)
        if bias is not None
        else "none"
    )
    cache_key = f"geocode:{cleaned.lower()}:{bias_key}:{limit}"

    cache = request.app.state.cache
    cached = cache.get(cache_key)
    if cached is not None:
        return cached

    settings = request.app.state.settings
    budget = request.app.state.budget
    client_key = _normalize_client_id(x_routewise_client_id)
    debug_override = resolve_debug_quota_override(
        x_routewise_debug_quota_override, settings
    )

    user_decision = budget.check_and_consume_user_quota(
        user_key=client_key,
        tier="guest",
        endpoint_group="search",
        debug_override=debug_override,
    )
    if not user_decision.allowed:
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail="Daily destination search quota reached.",
        )

    provider = request.app.state.providers.geocoding
    prov_decision = budget.check_and_consume_provider_quota(provider.name)
    if not prov_decision.allowed:
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail="Geocoding provider daily limit reached.",
        )

    results = await provider.geocode(query=cleaned, bias_center=bias, limit=limit)
    cache.set(cache_key, results)
    return results

