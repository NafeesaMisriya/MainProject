"""Dev-only Overpass Places fallback (strictly disabled outside development)."""

import httpx

from app.core.config import Settings
from app.schemas.common import GeoPoint
from app.schemas.place import CanonicalPlace
from app.services.providers.base import (
    PlacesProvider,
    ProviderDisabledError,
    ProviderQuotaExceededError,
    ProviderUnavailableError,
    haversine_meters,
)

OVERPASS_INTERPRETER_URL = "https://overpass-api.de/api/interpreter"
OSM_ATTRIBUTION = "© OpenStreetMap contributors (ODbL)"

_OSM_TAG_FILTERS: dict[str, tuple[str, str]] = {
    "cafe": ("amenity", "cafe"),
    "restaurant": ("amenity", "restaurant"),
    "tourist_attraction": ("tourism", "attraction"),
    "fuel": ("amenity", "fuel"),
    "pharmacy": ("amenity", "pharmacy"),
    "hospital": ("amenity", "hospital"),
    "hotel": ("tourism", "hotel"),
    "parking": ("amenity", "parking"),
}


class OverpassPlacesProvider(PlacesProvider):
    """Dev-only Overpass fallback; never permitted in non-development environments."""

    name = "overpass_dev"
    attribution = OSM_ATTRIBUTION

    def __init__(
        self,
        settings: Settings,
        http_client: httpx.AsyncClient | None = None,
    ) -> None:
        self._settings = settings
        self._client = http_client

    def _ensure_dev_allowed(self) -> None:
        if not self._settings.overpass_allowed:
            raise ProviderDisabledError(
                "OverpassPlacesProvider is a dev-only fallback and is disabled."
            )

    async def search_nearby(
        self,
        center: GeoPoint,
        radius_meters: int,
        categories: list[str],
        limit: int = 20,
    ) -> list[CanonicalPlace]:
        self._ensure_dev_allowed()
        bounded_radius = max(100, min(radius_meters, 5000))
        clauses: list[str] = []
        for cat in categories:
            tag = _OSM_TAG_FILTERS.get(cat.strip().lower())
            if tag:
                k, v = tag
                clauses.append(
                    f'node["{k}"="{v}"](around:{bounded_radius},{center.latitude},{center.longitude});'
                )
        if not clauses:
            clauses.append(
                f'node["amenity"="cafe"](around:{bounded_radius},{center.latitude},{center.longitude});'
            )

        query = f"[out:json][timeout:10];({''.join(clauses)});out body {min(limit, 30)};"
        try:
            if self._client is not None:
                response = await self._client.post(
                    OVERPASS_INTERPRETER_URL, data={"data": query}, timeout=12.0
                )
            else:
                async with httpx.AsyncClient(timeout=12.0) as client:
                    response = await client.post(
                        OVERPASS_INTERPRETER_URL, data={"data": query}
                    )
        except httpx.HTTPError as exc:
            raise ProviderUnavailableError(
                f"Overpass dev request failed: {type(exc).__name__}"
            ) from exc

        if response.status_code == 429:
            raise ProviderQuotaExceededError("Overpass dev slot/rate limit exceeded.")
        if response.status_code >= 400:
            raise ProviderUnavailableError(
                f"Overpass returned HTTP {response.status_code}."
            )

        elements = response.json().get("elements") or []
        results: list[CanonicalPlace] = []
        for elem in elements[:limit]:
            tags = elem.get("tags") or {}
            name = tags.get("name")
            lat = elem.get("lat")
            lon = elem.get("lon")
            if not name or lat is None or lon is None:
                continue
            point = GeoPoint(latitude=float(lat), longitude=float(lon))
            opening_hours = tags.get("opening_hours")
            inferred_cat = tags.get("amenity") or tags.get("tourism") or "other"
            results.append(
                CanonicalPlace(
                    place_id=f"osm:node/{elem.get('id')}",
                    provider=self.name,
                    name=str(name),
                    category=str(inferred_cat),
                    categories=[str(inferred_cat)],
                    location=point,
                    address=tags.get("addr:full") or tags.get("addr:street"),
                    distance_meters=round(haversine_meters(center, point), 1),
                    rating=None,
                    review_count=None,
                    price_level=None,
                    open_now=None,
                    opening_hours_text=str(opening_hours) if opening_hours else None,
                    phone=tags.get("phone"),
                    website=tags.get("website"),
                    photo_url=None,
                    data_availability={
                        "rating": "unavailable",
                        "opening_hours": "available" if opening_hours else "unavailable",
                        "photo": "unavailable",
                    },
                    attribution=self.attribution,
                )
            )
        return results

    async def get_place_details(self, place_id: str) -> CanonicalPlace | None:
        self._ensure_dev_allowed()
        return None

