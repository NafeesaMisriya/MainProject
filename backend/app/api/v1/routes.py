"""Route alternatives & preference selection endpoint (zero-cost ORS + Geoapify fallback)."""

from typing import Annotated

from fastapi import APIRouter, Header, Request

from app.core.auth import resolve_principal
from app.core.budget import (
    DEBUG_QUOTA_OVERRIDE_HEADER,
    resolve_debug_quota_override,
)
from app.schemas.route import RouteAlternativesRequest, RouteAlternativesResponse
from app.services.route_service import RouteDiscoveryService

router = APIRouter(prefix="/routes", tags=["routes"])

AuthHeader = Annotated[str | None, Header()]
ClientIdHeader = Annotated[str | None, Header()]


@router.post("/alternatives", response_model=RouteAlternativesResponse)
async def compute_route_alternatives(
    payload: RouteAlternativesRequest,
    request: Request,
    authorization: AuthHeader = None,
    x_routewise_client_id: ClientIdHeader = None,
    x_routewise_debug_quota_override: str | None = Header(
        default=None, alias=DEBUG_QUOTA_OVERRIDE_HEADER
    ),
) -> RouteAlternativesResponse:
    """Compute primary + alternative routes respecting user preferences and avoidances."""
    principal = await resolve_principal(
        request, authorization=authorization, client_id=x_routewise_client_id
    )
    debug_override = resolve_debug_quota_override(
        x_routewise_debug_quota_override, request.app.state.settings
    )
    service = RouteDiscoveryService(
        registry=request.app.state.providers,
        cache=request.app.state.cache,
        budget=request.app.state.budget,
    )
    plans, err = await service.compute_cached_routes(
        origin=payload.origin,
        destination=payload.destination,
        intermediates=payload.intermediates or None,
        options=payload.options,
        user_key=principal.user_key,
        user_tier=principal.tier,
        debug_override=debug_override,
        consume_user_quota=True,
    )
    if not plans:
        return RouteAlternativesResponse(
            selected_route=None,
            alternatives=[],
            limited_mode=True,
            limited_reason=err or "route_unavailable",
            provider_used=request.app.state.providers.routing.name,
            attribution=request.app.state.providers.routing.attribution,
        )
    return RouteAlternativesResponse(
        selected_route=plans[0],
        alternatives=plans,
        limited_mode=False,
        limited_reason=None,
        provider_used=plans[0].provider,
        attribution=plans[0].attribution,
    )

