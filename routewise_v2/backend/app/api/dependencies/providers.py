"""FastAPI dependency providers for DB sessions, Google Maps clients, and domain services."""

from __future__ import annotations

from collections.abc import AsyncGenerator

from fastapi import Depends, Request
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import Settings, get_settings
from app.providers.google_maps.maps_places_client import GooglePlacesClient
from app.providers.google_maps.routes_client import GoogleRoutesClient
from app.providers.google_maps.usage_tracker import ProviderUsageGuard
from app.services.discovery.discovery_service import DiscoveryService
from app.services.journey.journey_service import JourneyService


def get_app_settings(request: Request) -> Settings:
    settings = getattr(request.app.state, "settings", None)
    return settings if isinstance(settings, Settings) else get_settings()


async def get_session(request: Request) -> AsyncGenerator[AsyncSession]:
    """Yield a request-scoped AsyncSession from app.state.session_factory."""
    async with request.app.state.session_factory() as session:
        yield session


def get_usage_guard(
    settings: Settings = Depends(get_app_settings),
    session: AsyncSession = Depends(get_session),
) -> ProviderUsageGuard:
    return ProviderUsageGuard(settings, session=session)


def get_places_client(
    settings: Settings = Depends(get_app_settings),
    usage_guard: ProviderUsageGuard = Depends(get_usage_guard),
) -> GooglePlacesClient:
    return GooglePlacesClient(settings, usage_guard=usage_guard)


def get_routes_client(
    settings: Settings = Depends(get_app_settings),
    usage_guard: ProviderUsageGuard = Depends(get_usage_guard),
) -> GoogleRoutesClient:
    return GoogleRoutesClient(settings, usage_guard=usage_guard)


def get_discovery_service(
    places_client: GooglePlacesClient = Depends(get_places_client),
    routes_client: GoogleRoutesClient = Depends(get_routes_client),
) -> DiscoveryService:
    return DiscoveryService(places_client=places_client, routes_client=routes_client)


def get_journey_service(
    routes_client: GoogleRoutesClient = Depends(get_routes_client),
) -> JourneyService:
    return JourneyService(routes_client=routes_client)
