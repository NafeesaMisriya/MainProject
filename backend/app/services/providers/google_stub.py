"""Disabled-by-default Google Maps Platform adapter stubs."""

from app.schemas.common import GeoPoint
from app.schemas.place import CanonicalPlace, GeocodeCandidate
from app.schemas.route import RouteOptions, RoutePlan
from app.services.providers.base import (
    GeocodingProvider,
    PlacesProvider,
    ProviderDisabledError,
    RoutingProvider,
)

_DISABLED_MSG = (
    "Google Maps Platform adapter is disabled under the zero-cost configuration. "
    "Explicit approval and ENABLE_GOOGLE_ADAPTER=true are required."
)


class GooglePlacesStub(PlacesProvider):
    name = "google_places_stub"
    attribution = "Google Maps Platform (Disabled)"

    def __init__(self, enabled: bool = False) -> None:
        self._enabled = enabled

    async def search_nearby(
        self,
        center: GeoPoint,
        radius_meters: int,
        categories: list[str],
        limit: int = 20,
    ) -> list[CanonicalPlace]:
        raise ProviderDisabledError(_DISABLED_MSG)

    async def get_place_details(self, place_id: str) -> CanonicalPlace | None:
        raise ProviderDisabledError(_DISABLED_MSG)


class GoogleRoutesStub(RoutingProvider):
    name = "google_routes_stub"
    attribution = "Google Maps Platform (Disabled)"

    def __init__(self, enabled: bool = False) -> None:
        self._enabled = enabled

    async def compute_route(
        self,
        origin: GeoPoint,
        destination: GeoPoint,
        intermediates: list[GeoPoint] | None = None,
        profile: str = "driving-car",
        options: RouteOptions | None = None,
    ) -> RoutePlan:
        raise ProviderDisabledError(_DISABLED_MSG)


class GoogleGeocodingStub(GeocodingProvider):
    name = "google_geocoding_stub"
    attribution = "Google Maps Platform (Disabled)"

    def __init__(self, enabled: bool = False) -> None:
        self._enabled = enabled

    async def geocode(
        self,
        query: str,
        bias_center: GeoPoint | None = None,
        limit: int = 5,
    ) -> list[GeocodeCandidate]:
        raise ProviderDisabledError(_DISABLED_MSG)

    async def reverse_geocode(self, point: GeoPoint) -> GeocodeCandidate | None:
        raise ProviderDisabledError(_DISABLED_MSG)

