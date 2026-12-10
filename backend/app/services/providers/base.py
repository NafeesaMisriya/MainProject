"""Abstract provider interfaces and shared provider exceptions."""

import math
from abc import ABC, abstractmethod

from app.schemas.common import GeoPoint
from app.schemas.place import CanonicalPlace, GeocodeCandidate
from app.schemas.route import RouteOptions, RoutePlan


class ProviderError(Exception):
    """Base error for provider failures."""


class ProviderDisabledError(ProviderError):
    """Raised when a disabled or dev-only provider is invoked in a forbidden context."""


class ProviderConfigError(ProviderError):
    """Raised when required provider credentials or configuration are missing."""


class ProviderQuotaExceededError(ProviderError):
    """Raised when a provider safety cap or upstream rate limit is reached."""


class ProviderUnavailableError(ProviderError):
    """Raised when an upstream provider fails or returns an invalid response."""


def haversine_meters(a: GeoPoint, b: GeoPoint) -> float:
    """Compute straight-line WGS84 distance in meters."""
    radius_earth_m = 6371000.0
    lat1 = math.radians(a.latitude)
    lat2 = math.radians(b.latitude)
    dlat = math.radians(b.latitude - a.latitude)
    dlng = math.radians(b.longitude - a.longitude)
    h = (
        math.sin(dlat / 2.0) ** 2
        + math.cos(lat1) * math.cos(lat2) * math.sin(dlng / 2.0) ** 2
    )
    return 2.0 * radius_earth_m * math.asin(math.sqrt(h))


class PlacesProvider(ABC):
    """Interface for nearby place discovery and place details."""

    name: str
    attribution: str

    @abstractmethod
    async def search_nearby(
        self,
        center: GeoPoint,
        radius_meters: int,
        categories: list[str],
        limit: int = 20,
    ) -> list[CanonicalPlace]:
        """Discover normalized nearby places around center."""

    @abstractmethod
    async def get_place_details(self, place_id: str) -> CanonicalPlace | None:
        """Fetch normalized place details for a provider place ID."""


class RoutingProvider(ABC):
    """Interface for route geometry and advisory turn-by-turn steps."""

    name: str
    attribution: str

    @abstractmethod
    async def compute_route(
        self,
        origin: GeoPoint,
        destination: GeoPoint,
        intermediates: list[GeoPoint] | None = None,
        profile: str = "driving-car",
        options: RouteOptions | None = None,
    ) -> RoutePlan:
        """Compute a route from origin through optional intermediates to destination."""

    async def compute_routes(
        self,
        origin: GeoPoint,
        destination: GeoPoint,
        intermediates: list[GeoPoint] | None = None,
        profile: str = "driving-car",
        options: RouteOptions | None = None,
    ) -> list[RoutePlan]:
        """Compute primary + alternative routes (defaults to single-element list)."""
        return [
            await self.compute_route(
                origin=origin,
                destination=destination,
                intermediates=intermediates,
                profile=profile,
                options=options,
            )
        ]


class GeocodingProvider(ABC):
    """Interface for forward autocomplete/geocoding and reverse geocoding."""

    name: str
    attribution: str

    @abstractmethod
    async def geocode(
        self,
        query: str,
        bias_center: GeoPoint | None = None,
        limit: int = 5,
    ) -> list[GeocodeCandidate]:
        """Resolve a free-text query to ranked geocoded candidates."""

    @abstractmethod
    async def reverse_geocode(self, point: GeoPoint) -> GeocodeCandidate | None:
        """Resolve coordinates to a nearby named place or address."""

