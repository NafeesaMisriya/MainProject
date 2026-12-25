"""Google Routes API endpoint for route calculation and alternatives."""

from __future__ import annotations

from fastapi import APIRouter, Depends
from pydantic import BaseModel, Field
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.dependencies.auth import get_current_principal
from app.api.dependencies.providers import get_routes_client, get_session, get_usage_guard
from app.core.auth import AuthPrincipal
from app.providers.google_maps.models import LatLngPoint, RouteAlternative
from app.providers.google_maps.routes_client import GoogleRoutesClient
from app.providers.google_maps.usage_tracker import ProviderUsageGuard

router = APIRouter(tags=["routes"])


class ComputeRouteRequest(BaseModel):
    origin: LatLngPoint
    destination: LatLngPoint
    intermediates: list[LatLngPoint] = Field(default_factory=list, max_length=5)
    compute_alternatives: bool = True
    avoid_tolls: bool = False
    avoid_highways: bool = False
    traffic_aware: bool = False


class ComputeRouteResponse(BaseModel):
    routes: list[RouteAlternative]
    provider: str = "google_routes_api"


@router.post("/routes/compute", response_model=ComputeRouteResponse)
async def compute_routes(
    body: ComputeRouteRequest,
    principal: AuthPrincipal = Depends(get_current_principal),
    routes_client: GoogleRoutesClient = Depends(get_routes_client),
    session: AsyncSession = Depends(get_session),
) -> ComputeRouteResponse:
    alternatives = await routes_client.compute_routes(
        origin=body.origin,
        destination=body.destination,
        intermediates=body.intermediates,
        compute_alternatives=body.compute_alternatives,
        avoid_tolls=body.avoid_tolls,
        avoid_highways=body.avoid_highways,
        traffic_aware=body.traffic_aware,
        user_key=principal.user_key,
    )
    await session.commit()
    return ComputeRouteResponse(routes=alternatives)


@router.get("/usage/summary")
async def get_usage_summary(
    _principal: AuthPrincipal = Depends(get_current_principal),
    usage_guard: ProviderUsageGuard = Depends(get_usage_guard),
) -> dict[str, int]:
    return {
        "google_places_today": await usage_guard.get_today_usage("google_places"),
        "google_routes_today": await usage_guard.get_today_usage("google_routes"),
        "google_matrix_elements_today": await usage_guard.get_today_usage(
            "google_routes_matrix", count_matrix_elements=True
        ),
    }
