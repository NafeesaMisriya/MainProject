"""Config-driven ProviderRegistry ensuring engine & UI remain provider-agnostic."""

from dataclasses import dataclass

import httpx

from app.core.config import Settings
from app.services.providers.base import (
    GeocodingProvider,
    PlacesProvider,
    ProviderConfigError,
    ProviderDisabledError,
    RoutingProvider,
)
from app.services.providers.geoapify_geocoding import GeoapifyGeocodingProvider
from app.services.providers.geoapify_places import GeoapifyPlacesProvider
from app.services.providers.geoapify_routing import GeoapifyRoutingProvider
from app.services.providers.google_stub import (
    GoogleGeocodingStub,
    GooglePlacesStub,
    GoogleRoutesStub,
)
from app.services.providers.local_fixture_provider import (
    LocalFixtureGeocodingProvider,
    LocalFixturePlacesProvider,
    LocalFixtureRoutingProvider,
)
from app.services.providers.ors_routing import OpenRouteServiceRoutingProvider
from app.services.providers.overpass_places import OverpassPlacesProvider


@dataclass(frozen=True)
class ProviderRegistry:
    """Resolved provider instances for Places, Routing, and Geocoding."""

    places: PlacesProvider
    places_dev_fallback: PlacesProvider | None
    routing: RoutingProvider
    geocoding: GeocodingProvider
    routing_fallback: RoutingProvider | None = None

    @classmethod
    def from_settings(
        cls,
        settings: Settings,
        http_client: httpx.AsyncClient | None = None,
    ) -> "ProviderRegistry":
        geoapify_key = (
            settings.geoapify_api_key.get_secret_value()
            if settings.geoapify_api_key
            else None
        )
        ors_key = (
            settings.ors_api_key.get_secret_value() if settings.ors_api_key else None
        )

        places_name = settings.places_provider.strip().lower()
        if places_name == "geoapify":
            places: PlacesProvider = GeoapifyPlacesProvider(
                api_key=geoapify_key, http_client=http_client
            )
        elif places_name == "overpass":
            if not settings.overpass_allowed:
                raise ProviderDisabledError(
                    "Overpass cannot be selected outside dev with ENABLE_OVERPASS_DEV_FALLBACK=true."
                )
            places = OverpassPlacesProvider(settings=settings, http_client=http_client)
        elif places_name == "local_fixture":
            places = LocalFixturePlacesProvider()
        elif places_name == "google":
            if not settings.enable_google_adapter:
                raise ProviderDisabledError(
                    "Google Places adapter is disabled by zero-cost configuration."
                )
            places = GooglePlacesStub(enabled=True)
        else:
            raise ProviderConfigError(f"Unsupported PLACES_PROVIDER: {places_name}")

        places_dev_fallback: PlacesProvider | None = (
            OverpassPlacesProvider(settings=settings, http_client=http_client)
            if settings.overpass_allowed
            else None
        )

        routing_name = settings.routing_provider.strip().lower()
        routing_fallback: RoutingProvider | None = None
        if routing_name == "ors":
            routing: RoutingProvider = OpenRouteServiceRoutingProvider(
                api_key=ors_key, http_client=http_client
            )
            if geoapify_key:
                routing_fallback = GeoapifyRoutingProvider(
                    api_key=geoapify_key, http_client=http_client
                )
        elif routing_name == "geoapify":
            routing = GeoapifyRoutingProvider(
                api_key=geoapify_key, http_client=http_client
            )
        elif routing_name == "local_fixture":
            routing = LocalFixtureRoutingProvider()
        elif routing_name == "google":
            if not settings.enable_google_adapter:
                raise ProviderDisabledError(
                    "Google Routes adapter is disabled by zero-cost configuration."
                )
            routing = GoogleRoutesStub(enabled=True)
        else:
            raise ProviderConfigError(f"Unsupported ROUTING_PROVIDER: {routing_name}")

        geocoding_name = settings.geocoding_provider.strip().lower()
        if geocoding_name == "geoapify":
            geocoding: GeocodingProvider = GeoapifyGeocodingProvider(
                api_key=geoapify_key, http_client=http_client
            )
        elif geocoding_name == "local_fixture":
            geocoding = LocalFixtureGeocodingProvider()
        elif geocoding_name == "google":
            if not settings.enable_google_adapter:
                raise ProviderDisabledError(
                    "Google Geocoding adapter is disabled by zero-cost configuration."
                )
            geocoding = GoogleGeocodingStub(enabled=True)
        else:
            raise ProviderConfigError(
                f"Unsupported GEOCODING_PROVIDER: {geocoding_name}"
            )

        return cls(
            places=places,
            places_dev_fallback=places_dev_fallback,
            routing=routing,
            routing_fallback=routing_fallback,
            geocoding=geocoding,
        )

