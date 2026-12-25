"""Google Places API (New) autocomplete and place-details endpoints."""

from __future__ import annotations

from fastapi import APIRouter, Depends, Query
from pydantic import BaseModel
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.dependencies.auth import get_current_principal
from app.api.dependencies.providers import get_places_client, get_session
from app.core.auth import AuthPrincipal
from app.providers.google_maps.maps_places_client import GooglePlacesClient
from app.providers.google_maps.models import AutocompleteSuggestion, NormalizedPlace

router = APIRouter(prefix="/places", tags=["places"])


class AutocompleteResponse(BaseModel):
    suggestions: list[AutocompleteSuggestion]


@router.get("/autocomplete", response_model=AutocompleteResponse)
async def autocomplete_places(
    q: str = Query(min_length=2, max_length=120),
    lat: float | None = Query(default=None, ge=-90.0, le=90.0),
    lng: float | None = Query(default=None, ge=-180.0, le=180.0),
    session_token: str | None = Query(default=None, max_length=128),
    principal: AuthPrincipal = Depends(get_current_principal),
    places_client: GooglePlacesClient = Depends(get_places_client),
    session: AsyncSession = Depends(get_session),
) -> AutocompleteResponse:
    suggestions = await places_client.autocomplete(
        input_text=q,
        latitude=lat,
        longitude=lng,
        session_token=session_token,
        user_key=principal.user_key,
    )
    await session.commit()
    return AutocompleteResponse(suggestions=suggestions)


@router.get("/{place_id}", response_model=NormalizedPlace)
async def get_place_details(
    place_id: str,
    enriched: bool = Query(default=True),
    principal: AuthPrincipal = Depends(get_current_principal),
    places_client: GooglePlacesClient = Depends(get_places_client),
    session: AsyncSession = Depends(get_session),
) -> NormalizedPlace:
    place = await places_client.get_place_details(
        place_id,
        enriched=enriched,
        user_key=principal.user_key,
    )
    await session.commit()
    return place
