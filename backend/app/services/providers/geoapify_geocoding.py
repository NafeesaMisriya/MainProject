"""Geoapify Geocoding & Autocomplete adapter (card-free zero-cost primary)."""

import httpx

from app.schemas.common import GeoPoint
from app.schemas.place import GeocodeCandidate
from app.services.providers.base import (
    GeocodingProvider,
    ProviderConfigError,
    ProviderQuotaExceededError,
    ProviderUnavailableError,
)
from app.services.providers.geoapify_places import GEOAPIFY_ATTRIBUTION

GEOAPIFY_AUTOCOMPLETE_URL = "https://api.geoapify.com/v1/geocode/autocomplete"
GEOAPIFY_REVERSE_URL = "https://api.geoapify.com/v1/geocode/reverse"


class GeoapifyGeocodingProvider(GeocodingProvider):
    """GeocodingProvider backed by Geoapify Geocoding API v1."""

    name = "geoapify"
    attribution = GEOAPIFY_ATTRIBUTION

    def __init__(
        self,
        api_key: str | None,
        http_client: httpx.AsyncClient | None = None,
    ) -> None:
        self._api_key = api_key.strip() if api_key else None
        self._client = http_client

    def _require_key(self) -> str:
        if not self._api_key:
            raise ProviderConfigError("GEOAPIFY_API_KEY is not configured.")
        return self._api_key

    async def geocode(
        self,
        query: str,
        bias_center: GeoPoint | None = None,
        limit: int = 5,
    ) -> list[GeocodeCandidate]:
        cleaned = query.strip()
        if len(cleaned) < 2:
            return []
        api_key = self._require_key()
        params: dict[str, object] = {
            "text": cleaned,
            "limit": max(1, min(limit, 10)),
            "format": "json",
            "apiKey": api_key,
        }
        if bias_center is not None:
            params["bias"] = f"proximity:{bias_center.longitude},{bias_center.latitude}"

        data = await self._get_json(GEOAPIFY_AUTOCOMPLETE_URL, params=params)
        results: list[GeocodeCandidate] = []
        for item in data.get("results") or []:
            candidate = self._normalize_item(item)
            if candidate is not None:
                results.append(candidate)
        return results

    async def reverse_geocode(self, point: GeoPoint) -> GeocodeCandidate | None:
        api_key = self._require_key()
        params: dict[str, object] = {
            "lat": point.latitude,
            "lon": point.longitude,
            "format": "json",
            "apiKey": api_key,
        }
        data = await self._get_json(GEOAPIFY_REVERSE_URL, params=params)
        items = data.get("results") or []
        if not items:
            return None
        return self._normalize_item(items[0])

    async def _get_json(self, url: str, params: dict[str, object]) -> dict:
        try:
            if self._client is not None:
                response = await self._client.get(url, params=params, timeout=10.0)
            else:
                async with httpx.AsyncClient(timeout=10.0) as client:
                    response = await client.get(url, params=params)
        except httpx.HTTPError as exc:
            raise ProviderUnavailableError(
                f"Geoapify geocoding request failed: {type(exc).__name__}"
            ) from exc

        if response.status_code == 429:
            raise ProviderQuotaExceededError("Geoapify rate/daily limit exceeded.")
        if response.status_code >= 400:
            raise ProviderUnavailableError(
                f"Geoapify geocoding returned HTTP {response.status_code}."
            )
        return response.json()

    def _normalize_item(self, item: dict) -> GeocodeCandidate | None:
        lat = item.get("lat")
        lon = item.get("lon")
        place_id = item.get("place_id")
        if lat is None or lon is None or not place_id:
            return None
        name = (
            item.get("name")
            or item.get("city")
            or item.get("town")
            or item.get("address_line1")
            or item.get("formatted")
        )
        if not name:
            return None
        return GeocodeCandidate(
            place_id=str(place_id),
            provider=self.name,
            name=str(name),
            formatted_address=item.get("formatted"),
            location=GeoPoint(latitude=float(lat), longitude=float(lon)),
            country=item.get("country"),
            region=item.get("state"),
            attribution=self.attribution,
        )

