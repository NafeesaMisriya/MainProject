"""Official Google Places API (New) client with explicit field masks and usage accounting."""

from __future__ import annotations

import asyncio
import time
from collections.abc import Sequence
from datetime import UTC, datetime
from typing import Any

import httpx

from app.core.config import Settings
from app.core.errors import ExternalProviderError
from app.providers.google_maps.error_mapper import map_google_http_error
from app.providers.google_maps.field_masks import (
    AUTOCOMPLETE_SESSION,
    DISCOVERY_MINIMAL,
    DISCOVERY_WITH_ROUTING,
    PLACE_DETAILS_BASIC,
    PLACE_DETAILS_ENRICHED,
    FieldMaskProfile,
    assert_safe_field_mask,
)
from app.providers.google_maps.models import (
    AutocompleteSuggestion,
    NormalizedPlace,
    PlaceProvenance,
)
from app.providers.google_maps.usage_tracker import ProviderUsageGuard

_PLACES_BASE_URL = "https://places.googleapis.com/v1"
_TRANSIENT_STATUS_CODES = frozenset({408, 500, 502, 503, 504})

_PRICE_LEVEL_MAP: dict[str, int] = {
    "PRICE_LEVEL_FREE": 0,
    "PRICE_LEVEL_INEXPENSIVE": 1,
    "PRICE_LEVEL_MODERATE": 2,
    "PRICE_LEVEL_EXPENSIVE": 3,
    "PRICE_LEVEL_VERY_EXPENSIVE": 4,
}


class _EphemeralTtlCache:
    """Short-lived in-memory cache for request deduplication (Google ToS compliant)."""

    def __init__(self, ttl_seconds: float = 900.0, max_entries: int = 256) -> None:
        self._ttl = ttl_seconds
        self._max_entries = max_entries
        self._store: dict[str, tuple[float, Any]] = {}

    def get(self, key: str) -> Any | None:
        entry = self._store.get(key)
        if entry is None:
            return None
        expires_at, value = entry
        if time.monotonic() >= expires_at:
            self._store.pop(key, None)
            return None
        return value

    def set(self, key: str, value: Any) -> None:
        if len(self._store) >= self._max_entries:
            oldest_key = min(self._store, key=lambda k: self._store[k][0])
            self._store.pop(oldest_key, None)
        self._store[key] = (time.monotonic() + self._ttl, value)


class GooglePlacesClient:
    """Async adapter for Google Places API (New) endpoints."""

    def __init__(
        self,
        settings: Settings,
        *,
        usage_guard: ProviderUsageGuard | None = None,
        http_client: httpx.AsyncClient | None = None,
        timeout_seconds: float = 12.0,
        max_retries: int = 1,
    ) -> None:
        self._settings = settings
        self._usage_guard = usage_guard or ProviderUsageGuard(settings)
        self._external_client = http_client
        self._timeout = timeout_seconds
        self._max_retries = max_retries
        self._cache = _EphemeralTtlCache(ttl_seconds=600.0)

    def _require_api_key(self) -> str:
        if not self._settings.google_places_enabled:
            raise ExternalProviderError(
                "Google Places API (New) is disabled by server configuration.",
                details={"provider": "google_places", "disabled": True},
            )
        secret = self._settings.google_maps_backend_api_key
        key = secret.get_secret_value().strip() if secret is not None else ""
        if not key:
            raise ExternalProviderError(
                "Google Maps backend API key is not configured.",
                details={"provider": "google_places", "missing_key": True},
            )
        return key

    async def _send(
        self,
        method: str,
        path: str,
        *,
        profile: FieldMaskProfile,
        operation: str,
        user_key: str,
        json_body: dict[str, Any] | None = None,
    ) -> dict[str, Any]:
        api_key = self._require_api_key()
        safe_mask = assert_safe_field_mask(profile.mask)

        await self._usage_guard.assert_within_budget(
            service="google_places",
            operation=operation,
            sku_tier=profile.sku_tier,
            field_mask_profile=profile.name,
            user_key=user_key,
        )

        headers = {
            "X-Goog-Api-Key": api_key,
            "X-Goog-FieldMask": safe_mask,
            "Content-Type": "application/json",
        }
        url = f"{_PLACES_BASE_URL}{path}"

        last_exc: Exception | None = None
        for attempt in range(self._max_retries + 1):
            try:
                if self._external_client is not None:
                    response = await self._external_client.request(
                        method,
                        url,
                        headers=headers,
                        json=json_body,
                        timeout=self._timeout,
                    )
                else:
                    async with httpx.AsyncClient(timeout=self._timeout) as client:
                        response = await client.request(
                            method,
                            url,
                            headers=headers,
                            json=json_body,
                        )

                if response.status_code == 200:
                    await self._usage_guard.record(
                        service="google_places",
                        operation=operation,
                        sku_tier=profile.sku_tier,
                        field_mask_profile=profile.name,
                        user_key=user_key,
                        status="ok",
                    )
                    data = response.json()
                    return data if isinstance(data, dict) else {}

                if response.status_code in _TRANSIENT_STATUS_CODES and attempt < self._max_retries:
                    await asyncio.sleep(0.25 * (attempt + 1))
                    continue

                mapped = map_google_http_error(
                    response,
                    service_name="google_places",
                    operation=operation,
                )
                await self._usage_guard.record(
                    service="google_places",
                    operation=operation,
                    sku_tier=profile.sku_tier,
                    field_mask_profile=profile.name,
                    user_key=user_key,
                    request_count=0,
                    status="error",
                    error_code=mapped.error_code,
                )
                raise mapped
            except httpx.TimeoutException as exc:
                last_exc = exc
                if attempt < self._max_retries:
                    await asyncio.sleep(0.25 * (attempt + 1))
                    continue
            except httpx.HTTPError as exc:
                last_exc = exc
                break

        await self._usage_guard.record(
            service="google_places",
            operation=operation,
            sku_tier=profile.sku_tier,
            field_mask_profile=profile.name,
            user_key=user_key,
            request_count=0,
            status="error",
            error_code="network_error",
        )
        raise ExternalProviderError(
            "Unable to reach Google Places API (New).",
            details={"provider": "google_places", "operation": operation},
        ) from last_exc

    async def search_nearby(
        self,
        *,
        latitude: float,
        longitude: float,
        radius_meters: float,
        included_types: Sequence[str] = (),
        max_result_count: int = 20,
        user_key: str = "system",
    ) -> list[NormalizedPlace]:
        """Discover places around a WGS84 point using `places:searchNearby`."""
        clamped_radius = max(100.0, min(float(radius_meters), 50_000.0))
        clamped_count = max(1, min(int(max_result_count), 20))
        sorted_types = sorted({t.strip() for t in included_types if t.strip()})

        cache_key = (
            f"nearby:{round(latitude, 3)}:{round(longitude, 3)}:"
            f"{int(round(clamped_radius / 250.0) * 250)}:{','.join(sorted_types)}:{clamped_count}"
        )
        cached = self._cache.get(cache_key)
        if cached is not None:
            return list(cached)

        body: dict[str, Any] = {
            "maxResultCount": clamped_count,
            "locationRestriction": {
                "circle": {
                    "center": {"latitude": latitude, "longitude": longitude},
                    "radius": clamped_radius,
                }
            },
        }
        if sorted_types:
            body["includedTypes"] = sorted_types

        data = await self._send(
            "POST",
            "/places:searchNearby",
            profile=DISCOVERY_MINIMAL,
            operation="search_nearby",
            user_key=user_key,
            json_body=body,
        )
        places = self._parse_places_list(data.get("places"), profile_name=DISCOVERY_MINIMAL.name)
        self._cache.set(cache_key, places)
        return list(places)

    async def search_text(
        self,
        *,
        text_query: str,
        latitude: float | None = None,
        longitude: float | None = None,
        radius_meters: float | None = None,
        encoded_polyline: str | None = None,
        max_result_count: int = 20,
        user_key: str = "system",
    ) -> list[NormalizedPlace]:
        """Search places by text query or Search Along Route (`searchAlongRouteParameters`)."""
        clean_query = text_query.strip()
        if not clean_query:
            return []

        clamped_count = max(1, min(int(max_result_count), 20))
        use_route = bool(encoded_polyline and encoded_polyline.strip())
        profile = DISCOVERY_WITH_ROUTING if use_route else DISCOVERY_MINIMAL

        body: dict[str, Any] = {
            "textQuery": clean_query,
            "pageSize": clamped_count,
        }
        if use_route:
            body["searchAlongRouteParameters"] = {
                "polyline": {"encodedPolyline": encoded_polyline.strip()}
            }
        elif latitude is not None and longitude is not None:
            bias_radius = max(100.0, min(float(radius_meters or 5000.0), 50_000.0))
            body["locationBias"] = {
                "circle": {
                    "center": {"latitude": latitude, "longitude": longitude},
                    "radius": bias_radius,
                }
            }

        try:
            data = await self._send(
                "POST",
                "/places:searchText",
                profile=profile,
                operation="search_along_route" if use_route else "search_text",
                user_key=user_key,
                json_body=body,
            )
        except ExternalProviderError as exc:
            # Retry with DISCOVERY_MINIMAL if routingSummaries is rejected on restricted keys
            if use_route and profile is DISCOVERY_WITH_ROUTING:
                data = await self._send(
                    "POST",
                    "/places:searchText",
                    profile=DISCOVERY_MINIMAL,
                    operation="search_along_route",
                    user_key=user_key,
                    json_body=body,
                )
                profile = DISCOVERY_MINIMAL
            else:
                raise exc

        return self._parse_places_list(data.get("places"), profile_name=profile.name)

    async def autocomplete(
        self,
        *,
        input_text: str,
        latitude: float | None = None,
        longitude: float | None = None,
        radius_meters: float = 25_000.0,
        session_token: str | None = None,
        user_key: str = "system",
    ) -> list[AutocompleteSuggestion]:
        """Destination search autocomplete via `places:autocomplete`."""
        cleaned = input_text.strip()
        if len(cleaned) < 2:
            return []

        body: dict[str, Any] = {"input": cleaned}
        if session_token and session_token.strip():
            body["sessionToken"] = session_token.strip()
        if latitude is not None and longitude is not None:
            body["locationBias"] = {
                "circle": {
                    "center": {"latitude": latitude, "longitude": longitude},
                    "radius": max(500.0, min(float(radius_meters), 50_000.0)),
                }
            }

        data = await self._send(
            "POST",
            "/places:autocomplete",
            profile=AUTOCOMPLETE_SESSION,
            operation="autocomplete",
            user_key=user_key,
            json_body=body,
        )

        suggestions: list[AutocompleteSuggestion] = []
        raw_items = data.get("suggestions")
        if not isinstance(raw_items, list):
            return suggestions

        for item in raw_items:
            if not isinstance(item, dict):
                continue
            pred = item.get("placePrediction")
            if not isinstance(pred, dict):
                continue
            place_id = str(pred.get("placeId") or "").strip()
            if not place_id:
                continue
            full_text = _extract_text(pred.get("text")) or ""
            structured = pred.get("structuredFormat")
            main_text = ""
            secondary_text: str | None = None
            if isinstance(structured, dict):
                main_text = _extract_text(structured.get("mainText")) or ""
                secondary_text = _extract_text(structured.get("secondaryText"))
            if not main_text:
                main_text = full_text or place_id
            if not full_text:
                full_text = f"{main_text}, {secondary_text}" if secondary_text else main_text
            suggestions.append(
                AutocompleteSuggestion(
                    place_id=place_id,
                    main_text=main_text,
                    secondary_text=secondary_text,
                    full_text=full_text,
                )
            )
        return suggestions

    async def get_place_details(
        self,
        place_id: str,
        *,
        enriched: bool = True,
        user_key: str = "system",
    ) -> NormalizedPlace:
        """Fetch place details with `PLACE_DETAILS_ENRICHED` or `PLACE_DETAILS_BASIC`."""
        clean_id = place_id.strip()
        if not clean_id:
            raise ValueError("place_id must be non-empty.")

        profile = PLACE_DETAILS_ENRICHED if enriched else PLACE_DETAILS_BASIC
        cache_key = f"details:{profile.name}:{clean_id}"
        cached = self._cache.get(cache_key)
        if isinstance(cached, NormalizedPlace):
            return cached

        data = await self._send(
            "GET",
            f"/places/{clean_id}",
            profile=profile,
            operation="place_details_enriched" if enriched else "place_details_basic",
            user_key=user_key,
        )
        parsed = self._parse_single_place(data, profile_name=profile.name)
        if parsed is None:
            raise ExternalProviderError(
                "Google Places Details response did not contain a valid place.",
                details={"provider": "google_places", "place_id": clean_id},
            )
        self._cache.set(cache_key, parsed)
        return parsed

    def _parse_places_list(
        self,
        raw_places: Any,
        *,
        profile_name: str,
    ) -> list[NormalizedPlace]:
        if not isinstance(raw_places, list):
            return []
        results: list[NormalizedPlace] = []
        for raw in raw_places:
            if not isinstance(raw, dict):
                continue
            parsed = self._parse_single_place(raw, profile_name=profile_name)
            if parsed is not None:
                results.append(parsed)
        return results

    def _parse_single_place(
        self,
        raw: dict[str, Any],
        *,
        profile_name: str,
    ) -> NormalizedPlace | None:
        place_id = str(raw.get("id") or "").strip()
        name = _extract_text(raw.get("displayName")) or ""
        loc = raw.get("location")
        if not place_id or not name or not isinstance(loc, dict):
            return None

        lat = loc.get("latitude")
        lng = loc.get("longitude")
        if not isinstance(lat, (int, float)) or not isinstance(lng, (int, float)):
            return None
        if not (-90.0 <= float(lat) <= 90.0 and -180.0 <= float(lng) <= 180.0):
            return None
        if float(lat) == 0.0 and float(lng) == 0.0:
            return None

        primary_type = raw.get("primaryType")
        raw_types = raw.get("types")
        provider_types = (
            [str(t).strip() for t in raw_types if isinstance(t, str) and t.strip()]
            if isinstance(raw_types, list)
            else []
        )

        rating_raw = raw.get("rating")
        rating = float(rating_raw) if isinstance(rating_raw, (int, float)) else None
        if rating is not None and not (1.0 <= rating <= 5.0):
            rating = None

        count_raw = raw.get("userRatingCount")
        review_count = int(count_raw) if isinstance(count_raw, int) and count_raw >= 0 else None

        price_raw = raw.get("priceLevel")
        price_level = _PRICE_LEVEL_MAP.get(str(price_raw)) if isinstance(price_raw, str) else None

        open_now: bool | None = None
        hours_text: list[str] = []
        for hours_key in ("currentOpeningHours", "regularOpeningHours"):
            hours_obj = raw.get(hours_key)
            if isinstance(hours_obj, dict):
                if open_now is None and isinstance(hours_obj.get("openNow"), bool):
                    open_now = hours_obj["openNow"]
                desc = hours_obj.get("weekdayDescriptions")
                if not hours_text and isinstance(desc, list):
                    hours_text = [str(line) for line in desc if isinstance(line, str)]

        cuisine_tags = _extract_cuisine_tags(provider_types)
        dietary_tags = _extract_dietary_tags(provider_types)

        return NormalizedPlace(
            place_id=place_id,
            name=name,
            latitude=float(lat),
            longitude=float(lng),
            primary_type=str(primary_type).strip() if isinstance(primary_type, str) else None,
            provider_types=provider_types,
            formatted_address=(
                str(raw["formattedAddress"]).strip()
                if isinstance(raw.get("formattedAddress"), str)
                else None
            ),
            business_status=(
                str(raw["businessStatus"]).strip()
                if isinstance(raw.get("businessStatus"), str)
                else None
            ),
            rating=rating,
            review_count=review_count,
            price_level=price_level,
            open_now=open_now,
            opening_hours_text=hours_text,
            cuisine_tags=cuisine_tags,
            dietary_tags=dietary_tags,
            provenance=PlaceProvenance(
                provider_place_id=place_id,
                retrieved_at=datetime.now(UTC),
                field_mask_profile=profile_name,
                field_verification_status="verified" if rating is not None else "partial",
            ),
        )


def _extract_text(obj: Any) -> str | None:
    if isinstance(obj, str):
        cleaned = obj.strip()
        return cleaned or None
    if isinstance(obj, dict):
        text = obj.get("text")
        if isinstance(text, str):
            cleaned = text.strip()
            return cleaned or None
    return None


def _extract_cuisine_tags(provider_types: Sequence[str]) -> list[str]:
    tags: list[str] = []
    for t in provider_types:
        if t.endswith("_restaurant") and t != "fast_food_restaurant":
            tags.append(t.removesuffix("_restaurant"))
        elif t in {"bakery", "coffee_shop", "cafe", "seafood_restaurant", "steak_house"}:
            tags.append(t)
    return sorted(set(tags))


def _extract_dietary_tags(provider_types: Sequence[str]) -> list[str]:
    tags: list[str] = []
    for t in provider_types:
        if t == "vegetarian_restaurant":
            tags.append("vegetarian")
        elif t == "vegan_restaurant":
            tags.append("vegan")
    return sorted(set(tags))
