"""Shared discovery service with geohash TTL caching, budget guards, and dedupe."""

import logging
from dataclasses import dataclass
from datetime import UTC, datetime

from app.core.budget import RequestBudgetGuard
from app.core.cache import TTLCache
from app.schemas.common import GeoPoint
from app.schemas.place import CanonicalPlace
from app.services.providers.base import (
    ProviderConfigError,
    ProviderDisabledError,
    ProviderError,
    ProviderQuotaExceededError,
    haversine_meters,
)
from app.services.providers.registry import ProviderRegistry

logger = logging.getLogger("routewise.discovery")

_GEOHASH_BASE32 = "0123456789bcdefghjkmnpqrstuvwxyz"


def encode_geohash(latitude: float, longitude: float, precision: int = 6) -> str:
    """Encode WGS84 lat/lng into a base32 geohash string (precision 6 ~ 1.2km x 0.6km)."""
    lat_interval = [-90.0, 90.0]
    lng_interval = [-180.0, 180.0]
    is_even = True
    bit = 0
    ch = 0
    geohash: list[str] = []

    while len(geohash) < precision:
        if is_even:
            mid = (lng_interval[0] + lng_interval[1]) / 2.0
            if longitude >= mid:
                ch |= 1 << (4 - bit)
                lng_interval[0] = mid
            else:
                lng_interval[1] = mid
        else:
            mid = (lat_interval[0] + lat_interval[1]) / 2.0
            if latitude >= mid:
                ch |= 1 << (4 - bit)
                lat_interval[0] = mid
            else:
                lat_interval[1] = mid
        is_even = not is_even
        if bit < 4:
            bit += 1
        else:
            geohash.append(_GEOHASH_BASE32[ch])
            bit = 0
            ch = 0
    return "".join(geohash)


def deduplicate_places(places: list[CanonicalPlace]) -> list[CanonicalPlace]:
    """Remove duplicate places by place_id or near-identical name + rounded coords."""
    seen_ids: set[str] = set()
    seen_fingerprints: set[tuple[str, float, float]] = set()
    unique: list[CanonicalPlace] = []
    for place in places:
        if place.place_id in seen_ids:
            continue
        fingerprint = (
            place.name.strip().lower(),
            round(place.location.latitude, 4),
            round(place.location.longitude, 4),
        )
        if fingerprint in seen_fingerprints:
            continue
        seen_ids.add(place.place_id)
        seen_fingerprints.add(fingerprint)
        unique.append(place)
    return unique


@dataclass(frozen=True)
class DiscoveryResult:
    """Outcome of a discovery call including limited-mode metadata."""

    places: list[CanonicalPlace]
    provider_used: str
    attribution: str
    cache_hit: bool = False
    limited_mode: bool = False
    limited_reason: str | None = None


class DiscoveryService:
    """Shared nearby discovery layer backed by TTLCache, RequestBudgetGuard, and ProviderRegistry."""

    def __init__(
        self,
        registry: ProviderRegistry,
        cache: TTLCache,
        budget: RequestBudgetGuard,
    ) -> None:
        self._registry = registry
        self._cache = cache
        self._budget = budget

    def _build_cache_key(
        self,
        center: GeoPoint,
        radius_meters: int,
        categories: list[str],
    ) -> str:
        gh = encode_geohash(center.latitude, center.longitude, precision=6)
        cats = ",".join(sorted({c.strip().lower() for c in categories if c.strip()}))
        radius_bucket = max(500, ((radius_meters + 499) // 500) * 500)
        time_bucket = int(datetime.now(UTC).timestamp() // 1800)
        return f"explore:{gh}:{cats}:{radius_bucket}:{time_bucket}"

    @staticmethod
    def _recompute_distances(
        places: list[CanonicalPlace], center: GeoPoint
    ) -> list[CanonicalPlace]:
        updated: list[CanonicalPlace] = []
        for p in places:
            dist = round(haversine_meters(center, p.location), 1)
            updated.append(p.model_copy(update={"distance_meters": dist}))
        return updated

    async def discover_nearby(
        self,
        center: GeoPoint,
        radius_meters: int,
        categories: list[str],
        user_key: str,
        user_tier: str = "guest",
        debug_override: bool = False,
        consume_user_quota: bool = True,
        limit: int = 25,
    ) -> DiscoveryResult:
        """Discover nearby places with geohash caching, quota guards, and clean degradation."""
        cache_key = self._build_cache_key(center, radius_meters, categories)
        cached = self._cache.get(cache_key)
        if cached is not None:
            cached_places, provider_used, attribution = cached
            return DiscoveryResult(
                places=self._recompute_distances(cached_places, center),
                provider_used=provider_used,
                attribution=attribution,
                cache_hit=True,
                limited_mode=False,
            )

        if consume_user_quota:
            user_decision = self._budget.check_and_consume_user_quota(
                user_key=user_key,
                tier=user_tier,
                endpoint_group="explore",
                debug_override=debug_override,
            )
            if not user_decision.allowed:
                return DiscoveryResult(
                    places=[],
                    provider_used=self._registry.places.name,
                    attribution=self._registry.places.attribution,
                    limited_mode=True,
                    limited_reason=user_decision.reason or "user_quota",
                )

        primary = self._registry.places
        provider_decision = self._budget.check_and_consume_provider_quota(primary.name)
        if provider_decision.allowed:
            try:
                raw_places = await primary.search_nearby(
                    center=center,
                    radius_meters=radius_meters,
                    categories=categories,
                    limit=limit,
                )
                deduped = deduplicate_places(
                    self._recompute_distances(raw_places, center)
                )
                self._cache.set(cache_key, (deduped, primary.name, primary.attribution))
                return DiscoveryResult(
                    places=deduped,
                    provider_used=primary.name,
                    attribution=primary.attribution,
                    cache_hit=False,
                    limited_mode=False,
                )
            except ProviderConfigError:
                logger.warning("Primary places provider not configured; checking fallback.")
                return await self._try_dev_fallback(
                    center=center,
                    radius_meters=radius_meters,
                    categories=categories,
                    limit=limit,
                    cache_key=cache_key,
                    fallback_reason="provider_not_configured",
                )
            except ProviderQuotaExceededError:
                logger.warning("Primary places provider quota exceeded; checking fallback.")
                return await self._try_dev_fallback(
                    center=center,
                    radius_meters=radius_meters,
                    categories=categories,
                    limit=limit,
                    cache_key=cache_key,
                    fallback_reason="provider_quota",
                )
            except ProviderError as exc:
                logger.warning("Primary places provider failed: %s", type(exc).__name__)
                return await self._try_dev_fallback(
                    center=center,
                    radius_meters=radius_meters,
                    categories=categories,
                    limit=limit,
                    cache_key=cache_key,
                    fallback_reason="provider_unavailable",
                )

        return await self._try_dev_fallback(
            center=center,
            radius_meters=radius_meters,
            categories=categories,
            limit=limit,
            cache_key=cache_key,
            fallback_reason=provider_decision.reason or "provider_budget",
        )

    async def _try_dev_fallback(
        self,
        center: GeoPoint,
        radius_meters: int,
        categories: list[str],
        limit: int,
        cache_key: str,
        fallback_reason: str,
    ) -> DiscoveryResult:
        fallback = self._registry.places_dev_fallback
        if fallback is not None:
            try:
                raw_places = await fallback.search_nearby(
                    center=center,
                    radius_meters=radius_meters,
                    categories=categories,
                    limit=limit,
                )
                deduped = deduplicate_places(
                    self._recompute_distances(raw_places, center)
                )
                self._cache.set(
                    cache_key, (deduped, fallback.name, fallback.attribution)
                )
                return DiscoveryResult(
                    places=deduped,
                    provider_used=fallback.name,
                    attribution=fallback.attribution,
                    cache_hit=False,
                    limited_mode=True,
                    limited_reason=f"fallback_dev:{fallback_reason}",
                )
            except (ProviderDisabledError, ProviderError):
                pass

        return DiscoveryResult(
            places=[],
            provider_used=self._registry.places.name,
            attribution=self._registry.places.attribution,
            cache_hit=False,
            limited_mode=True,
            limited_reason=fallback_reason,
        )

    async def get_place_details(self, place_id: str) -> CanonicalPlace | None:
        """Fetch normalized place details with TTL caching."""
        cache_key = f"place_details:{place_id}"
        cached = self._cache.get(cache_key)
        if cached is not None:
            return cached
        primary = self._registry.places
        decision = self._budget.check_and_consume_provider_quota(primary.name)
        if not decision.allowed:
            return None
        details = await primary.get_place_details(place_id)
        if details is not None:
            self._cache.set(cache_key, details)
        return details
