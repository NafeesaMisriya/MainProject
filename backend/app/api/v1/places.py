"""Place details endpoint backed by DiscoveryService + TTL cache."""

from fastapi import APIRouter, HTTPException, Request, status

from app.schemas.place import CanonicalPlace
from app.services.discovery_service import DiscoveryService

router = APIRouter(prefix="/places", tags=["places"])


@router.get("/{place_id}", response_model=CanonicalPlace)
async def get_place_details(place_id: str, request: Request) -> CanonicalPlace:
    """Return normalized place details for a provider place ID."""
    discovery = DiscoveryService(
        registry=request.app.state.providers,
        cache=request.app.state.cache,
        budget=request.app.state.budget,
    )
    place = await discovery.get_place_details(place_id)
    if place is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Place details unavailable.",
        )
    return place

