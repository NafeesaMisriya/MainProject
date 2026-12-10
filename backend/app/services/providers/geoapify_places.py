"""Geoapify Places API adapter (card-free zero-cost primary Places provider)."""

import httpx

from app.schemas.common import GeoPoint
from app.schemas.place import CanonicalPlace
from app.services.providers.base import (
    PlacesProvider,
    ProviderConfigError,
    ProviderQuotaExceededError,
    ProviderUnavailableError,
    haversine_meters,
)

GEOAPIFY_PLACES_URL = "https://api.geoapify.com/v2/places"
GEOAPIFY_PLACE_DETAILS_URL = "https://api.geoapify.com/v2/place-details"
GEOAPIFY_ATTRIBUTION = "Powered by Geoapify | © OpenStreetMap contributors"

_CATEGORY_TO_GEOAPIFY: dict[str, str] = {
    "cafe": "catering.cafe",
    "restaurant": "catering.restaurant",
    "fast_food": "catering.fast_food",
    "special_food": "catering",
    "tourist_attraction": "tourism.attraction",
    "scenic": "tourism.sights,natural",
    "fuel": "service.vehicle.fuel",
    "ev_charging": "service.vehicle.charging_station",
    "shopping": "commercial.shopping_mall,commercial.supermarket",
    "rest_area": "amenity.toilet,highway.rest_area",
    "hotel": "accommodation.hotel",
    "hospital": "healthcare.hospital",
    "pharmacy": "healthcare.pharmacy",
    "parking": "parking",
    "other": "tourism,catering,amenity",
}


def map_categories_to_geoapify(categories: list[str]) -> str:
    """Translate RouteWise canonical categories to Geoapify category tags."""
    mapped: list[str] = []
    for cat in categories:
        token = _CATEGORY_TO_GEOAPIFY.get(cat.strip().lower())
        if token:
            mapped.extend(part for part in token.split(",") if part not in mapped)
    if not mapped:
        mapped = ["catering.cafe", "catering.restaurant", "tourism.attraction"]
    return ",".join(mapped)


def _infer_canonical_category(raw_categories: list[str], requested: list[str]) -> str:
    lowered = [c.lower() for c in raw_categories]
    for canonical, geo_prefix in _CATEGORY_TO_GEOAPIFY.items():
        prefixes = geo_prefix.split(",")
        if any(any(c.startswith(p) for p in prefixes) for c in lowered):
            return canonical
    return requested[0] if requested else "other"


class GeoapifyPlacesProvider(PlacesProvider):
    """PlacesProvider backed by Geoapify Places API v2."""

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

    async def search_nearby(
        self,
        center: GeoPoint,
        radius_meters: int,
        categories: list[str],
        limit: int = 20,
    ) -> list[CanonicalPlace]:
        api_key = self._require_key()
        bounded_radius = max(100, min(radius_meters, 50000))
        bounded_limit = max(1, min(limit, 50))
        params = {
            "categories": map_categories_to_geoapify(categories),
            "filter": f"circle:{center.longitude},{center.latitude},{bounded_radius}",
            "bias": f"proximity:{center.longitude},{center.latitude}",
            "limit": bounded_limit,
            "apiKey": api_key,
        }

        data = await self._get_json(GEOAPIFY_PLACES_URL, params=params)
        features = data.get("features") or []
        results: list[CanonicalPlace] = []
        for feature in features:
            place = self._normalize_feature(feature, center=center, requested=categories)
            if place is not None:
                results.append(place)
        return results

    async def get_place_details(self, place_id: str) -> CanonicalPlace | None:
        api_key = self._require_key()
        params = {"id": place_id, "apiKey": api_key}
        data = await self._get_json(GEOAPIFY_PLACE_DETAILS_URL, params=params)
        features = data.get("features") or []
        if not features:
            return None
        return self._normalize_feature(features[0], center=None, requested=[])

    async def _get_json(self, url: str, params: dict[str, object]) -> dict:
        try:
            if self._client is not None:
                response = await self._client.get(url, params=params, timeout=12.0)
            else:
                async with httpx.AsyncClient(timeout=12.0) as client:
                    response = await client.get(url, params=params)
        except httpx.HTTPError as exc:
            raise ProviderUnavailableError(
                f"Geoapify places request failed: {type(exc).__name__}"
            ) from exc

        if response.status_code == 429:
            raise ProviderQuotaExceededError("Geoapify daily/rate limit exceeded.")
        if response.status_code >= 400:
            raise ProviderUnavailableError(
                f"Geoapify places returned HTTP {response.status_code}."
            )
        return response.json()

    def _normalize_feature(
        self,
        feature: dict,
        center: GeoPoint | None,
        requested: list[str],
    ) -> CanonicalPlace | None:
        props = feature.get("properties") or {}
        geom = feature.get("geometry") or {}
        coords = geom.get("coordinates") or []
        if len(coords) < 2:
            return None

        lng, lat = float(coords[0]), float(coords[1])
        point = GeoPoint(latitude=lat, longitude=lng)
        raw_cats = [str(c) for c in (props.get("categories") or [])]
        name = props.get("name") or props.get("address_line1") or props.get("formatted")
        place_id = props.get("place_id")
        if not name or not place_id:
            return None

        raw_ds = (props.get("datasource") or {}).get("raw") or {}
        opening_hours = props.get("opening_hours") or raw_ds.get("opening_hours")
        phone = (
            (props.get("contact") or {}).get("phone")
            or raw_ds.get("phone")
            or raw_ds.get("contact:phone")
        )
        website = props.get("website") or raw_ds.get("website")
        distance = props.get("distance")
        if distance is None and center is not None:
            distance = round(haversine_meters(center, point), 1)

        catering = props.get("catering") or {}
        facilities = props.get("facilities") or {}

        raw_cuisine = catering.get("cuisine") or raw_ds.get("cuisine") or ""
        cuisine_specialities = [
            part.strip().replace("_", " ").title()
            for part in str(raw_cuisine).replace(",", ";").split(";")
            if part.strip()
        ]

        dietary_tags: list[str] = []
        diet_block = catering.get("diet") or {}
        for diet_name in ("vegetarian", "vegan", "halal", "jain", "kosher", "gluten_free"):
            if diet_block.get(diet_name) is True or str(
                raw_ds.get(f"diet:{diet_name}", "")
            ).strip().lower() in {"yes", "only"}:
                dietary_tags.append(diet_name.replace("_", " "))

        highlights: list[str] = []
        if facilities.get("internet_access") is True or str(
            raw_ds.get("internet_access", "")
        ).strip().lower() in {"wlan", "wifi", "yes"}:
            highlights.append("Wi-Fi available")
        if facilities.get("outdoor_seating") is True or str(
            raw_ds.get("outdoor_seating", "")
        ).strip().lower() == "yes":
            highlights.append("Outdoor seating")
        if facilities.get("wheelchair") is True or str(
            raw_ds.get("wheelchair", "")
        ).strip().lower() == "yes":
            highlights.append("Wheelchair accessible")
        if facilities.get("takeaway") is True or str(
            raw_ds.get("takeaway", "")
        ).strip().lower() in {"yes", "only"}:
            highlights.append("Takeaway available")
        if facilities.get("air_conditioning") is True or str(
            raw_ds.get("air_conditioning", "")
        ).strip().lower() == "yes":
            highlights.append("Air-conditioned")

        return CanonicalPlace(
            place_id=str(place_id),
            provider=self.name,
            name=str(name),
            category=_infer_canonical_category(raw_cats, requested),
            categories=raw_cats,
            location=point,
            address=props.get("formatted"),
            distance_meters=float(distance) if distance is not None else None,
            rating=None,
            review_count=None,
            price_level=None,
            open_now=None,
            opening_hours_text=str(opening_hours) if opening_hours else None,
            phone=str(phone) if phone else None,
            website=str(website) if website else None,
            photo_url=None,
            highlights=highlights,
            cuisine_specialities=cuisine_specialities,
            dietary_tags=dietary_tags,
            popular_dishes=[],
            data_availability={
                "rating": "unavailable",
                "opening_hours": "available" if opening_hours else "unavailable",
                "photo": "unavailable",
            },
            attribution=self.attribution,
        )

