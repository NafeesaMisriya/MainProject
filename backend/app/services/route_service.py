"""Destination-mode route computation, corridor point sampling, and top-K detour estimation."""

import logging
import math
from dataclasses import dataclass, field

from app.core.budget import RequestBudgetGuard
from app.core.cache import TTLCache
from app.schemas.common import GeoPoint
from app.schemas.place import CanonicalPlace
from app.schemas.route import RouteOptions, RoutePlan
from app.services.discovery_service import (
    DiscoveryService,
    deduplicate_places,
    encode_geohash,
)
from app.services.providers.base import (
    ProviderConfigError,
    ProviderError,
    ProviderQuotaExceededError,
    haversine_meters,
)
from app.services.providers.registry import ProviderRegistry

logger = logging.getLogger("routewise.route")


def sample_corridor_points(
    geometry_points: list[GeoPoint],
    max_samples: int = 5,
) -> list[GeoPoint]:
    """Sample up to max_samples evenly spaced points along a route polyline."""
    if not geometry_points:
        return []
    if len(geometry_points) <= max_samples:
        return list(geometry_points)

    # Compute cumulative arc-length distances along the polyline
    cum_dist = [0.0]
    for i in range(1, len(geometry_points)):
        cum_dist.append(
            cum_dist[-1] + haversine_meters(geometry_points[i - 1], geometry_points[i])
        )
    total = cum_dist[-1]
    if total <= 0.0:
        return [geometry_points[0]]

    # Sample interior fractions (e.g. for 5 samples: 0.15, 0.325, 0.50, 0.675, 0.85)
    samples: list[GeoPoint] = []
    for idx in range(max_samples):
        frac = (idx + 0.75) / (max_samples + 0.5)
        target_d = total * frac
        best_i = 0
        for i, d in enumerate(cum_dist):
            if d >= target_d:
                best_i = i
                break
        samples.append(geometry_points[best_i])
    return samples


def _cumulative_distances_meters(polyline: list[GeoPoint]) -> list[float]:
    """Return cumulative along-route distance in meters for each polyline vertex."""
    if not polyline:
        return []
    cum = [0.0]
    for i in range(1, len(polyline)):
        cum.append(cum[-1] + haversine_meters(polyline[i - 1], polyline[i]))
    return cum


def project_point_onto_polyline(
    point: GeoPoint,
    polyline: list[GeoPoint],
) -> tuple[float, float, int]:
    """Project point onto polyline segments, returning (chainage_m, lateral_dist_m, seg_idx).

    Uses local equirectangular tangent-plane projection per segment so sparse straight
    segments and curved segments both yield accurate continuous along-route progress.
    """
    if not polyline:
        return 0.0, float("inf"), 0
    if len(polyline) == 1:
        return 0.0, haversine_meters(point, polyline[0]), 0

    cum = _cumulative_distances_meters(polyline)
    best_dist = float("inf")
    best_chainage = 0.0
    best_seg_idx = 0

    for i in range(len(polyline) - 1):
        a = polyline[i]
        b = polyline[i + 1]
        seg_len = cum[i + 1] - cum[i]

        lat0 = math.radians((a.latitude + b.latitude) * 0.5)
        m_per_lat = 111320.0
        m_per_lng = 111320.0 * max(1e-6, math.cos(lat0))

        dx = (b.longitude - a.longitude) * m_per_lng
        dy = (b.latitude - a.latitude) * m_per_lat
        seg_len_sq = (dx * dx) + (dy * dy)

        if seg_len_sq <= 1e-9:
            t = 0.0
        else:
            px = (point.longitude - a.longitude) * m_per_lng
            py = (point.latitude - a.latitude) * m_per_lat
            t = max(0.0, min(1.0, ((px * dx) + (py * dy)) / seg_len_sq))

        proj = GeoPoint(
            latitude=a.latitude + t * (b.latitude - a.latitude),
            longitude=a.longitude + t * (b.longitude - a.longitude),
        )
        dist = haversine_meters(point, proj)
        chainage = cum[i] + (t * seg_len)
        if dist < best_dist - 1e-6 or (
            abs(dist - best_dist) <= 1e-6 and chainage >= best_chainage
        ):
            best_dist = dist
            best_chainage = chainage
            best_seg_idx = i

    return best_chainage, best_dist, best_seg_idx


def min_distance_to_polyline_meters(
    point: GeoPoint, polyline: list[GeoPoint]
) -> float:
    """Compute shortest straight-line distance from point to any segment on polyline."""
    if not polyline:
        return float("inf")
    _, dist, _ = project_point_onto_polyline(point, polyline)
    return dist


def nearest_vertex_index(point: GeoPoint, polyline: list[GeoPoint]) -> int:
    """Return index of the polyline vertex closest to point."""
    if not polyline:
        return 0
    return min(
        range(len(polyline)),
        key=lambda idx: haversine_meters(point, polyline[idx]),
    )


def slice_remaining_route(
    polyline: list[GeoPoint], current_location: GeoPoint
) -> tuple[list[GeoPoint], int]:
    """Slice a route polyline from the user's projected position forward to destination."""
    if len(polyline) < 2:
        return list(polyline), 0
    _, _, seg_idx = project_point_onto_polyline(current_location, polyline)
    # Keep current location as first point so corridor sampling starts ahead of the user.
    remaining = [current_location, *polyline[seg_idx + 1 :]]
    if len(remaining) < 2:
        remaining = [current_location, polyline[-1]]
    return remaining, seg_idx


def slice_lookahead_route(
    remaining_polyline: list[GeoPoint], max_lookahead_meters: float
) -> list[GeoPoint]:
    """Limit corridor sampling to the upcoming segment ahead of the user's current GPS."""
    if len(remaining_polyline) < 2 or max_lookahead_meters <= 0:
        return list(remaining_polyline)
    window: list[GeoPoint] = [remaining_polyline[0]]
    accumulated = 0.0
    for idx in range(1, len(remaining_polyline)):
        prev = remaining_polyline[idx - 1]
        curr = remaining_polyline[idx]
        seg = haversine_meters(prev, curr)
        if accumulated + seg >= max_lookahead_meters and seg > 0.0:
            frac = max(0.0, min(1.0, (max_lookahead_meters - accumulated) / seg))
            window.append(
                GeoPoint(
                    latitude=prev.latitude + frac * (curr.latitude - prev.latitude),
                    longitude=prev.longitude + frac * (curr.longitude - prev.longitude),
                )
            )
            break
        window.append(curr)
        accumulated += seg
    return window


def is_place_ahead_on_route(
    place_location: GeoPoint,
    full_polyline: list[GeoPoint],
    user_vertex_idx: int = 0,
    behind_tolerance_meters: float = 150.0,
    *,
    user_location: GeoPoint | None = None,
    user_progress_meters: float | None = None,
) -> bool:
    """Return False if a place's projected route chainage is behind the user's progress."""
    if len(full_polyline) < 2:
        return True

    if user_progress_meters is not None:
        user_chainage = user_progress_meters
    elif user_location is not None:
        user_chainage, _, _ = project_point_onto_polyline(user_location, full_polyline)
    else:
        if user_vertex_idx <= 0:
            return True
        cum = _cumulative_distances_meters(full_polyline)
        clamped_idx = min(user_vertex_idx, len(cum) - 1)
        user_chainage = cum[clamped_idx]

    if user_chainage <= 0.0:
        return True

    place_chainage, _, _ = project_point_onto_polyline(place_location, full_polyline)
    return place_chainage >= (user_chainage - behind_tolerance_meters)


@dataclass(frozen=True)
class CorridorDiscoveryResult:
    """Result of route calculation + corridor POI discovery + top-K detours."""

    route: RoutePlan | None
    places: list[CanonicalPlace]
    detours: dict[str, tuple[float, float]]  # place_id -> (detour_min, detour_m)
    corridor_distances: dict[str, float]  # place_id -> min straight-line m to route
    provider_used: str
    attribution: str
    along_route_distances: dict[str, float] = field(default_factory=dict)
    limited_mode: bool = False
    limited_reason: str | None = None


def build_route_cache_key(
    origin: GeoPoint,
    destination: GeoPoint,
    intermediates: list[GeoPoint] | None = None,
    options: RouteOptions | None = None,
) -> str:
    """Build deterministic geohash-bucketed cache key shared by Route & Journey services."""
    o_gh = encode_geohash(origin.latitude, origin.longitude, precision=6)
    d_gh = encode_geohash(destination.latitude, destination.longitude, precision=6)
    mid_gh = ",".join(
        encode_geohash(p.latitude, p.longitude, precision=6)
        for p in (intermediates or [])
    )
    opt_sig = options.cache_signature() if options is not None else "default"
    return f"route:{o_gh}:{mid_gh}:{d_gh}:{opt_sig}"


def label_and_rank_alternatives(
    routes: list[RoutePlan],
    preference: str = "fastest",
) -> list[RoutePlan]:
    """Honestly label Fastest / Shortest / Easiest without mislabelling easiest as fastest."""
    if not routes:
        return []
    fastest_idx = min(range(len(routes)), key=lambda i: routes[i].duration_seconds)
    shortest_idx = min(range(len(routes)), key=lambda i: routes[i].distance_meters)
    easiest_idx = min(
        range(len(routes)),
        key=lambda i: (
            routes[i].complexity_score
            if routes[i].complexity_score is not None
            else float(routes[i].maneuver_count)
        ),
    )

    labeled: list[RoutePlan] = []
    for idx, r in enumerate(routes):
        tags: list[str] = []
        if idx == fastest_idx:
            tags.append("Fastest")
        if idx == shortest_idx and idx != fastest_idx:
            tags.append("Shortest")
        if idx == easiest_idx and idx not in {fastest_idx, shortest_idx}:
            tags.append("Easiest")
        elif idx == easiest_idx and preference == "easiest":
            # Explicitly show Easiest alongside Fastest/Shortest if it ties, never falsely
            if "Easiest" not in tags:
                tags.append("Easiest")
        label = " · ".join(tags) if tags else f"Alternative {idx + 1}"
        labeled.append(r.model_copy(update={"label": label}))

    if preference == "shortest":
        preferred_idx = shortest_idx
    elif preference == "easiest":
        preferred_idx = easiest_idx
    else:
        preferred_idx = fastest_idx

    ordered = [labeled[preferred_idx]] + [
        r for i, r in enumerate(labeled) if i != preferred_idx
    ]
    return ordered


class RouteDiscoveryService:
    """Computes routes, samples bounded corridor points, and calculates top-K detours."""

    def __init__(
        self,
        registry: ProviderRegistry,
        cache: TTLCache,
        budget: RequestBudgetGuard,
    ) -> None:
        self._registry = registry
        self._cache = cache
        self._budget = budget
        self._discovery = DiscoveryService(
            registry=registry, cache=cache, budget=budget
        )

    async def compute_cached_routes(
        self,
        origin: GeoPoint,
        destination: GeoPoint,
        intermediates: list[GeoPoint] | None = None,
        options: RouteOptions | None = None,
        user_key: str = "local-guest",
        user_tier: str = "guest",
        debug_override: bool = False,
        consume_user_quota: bool = True,
    ) -> tuple[list[RoutePlan], str | None]:
        """Compute primary + alternative routes with TTL caching, budget guards, and fallback."""
        opts = options or RouteOptions(include_alternatives=True)
        cache_key = build_route_cache_key(
            origin, destination, intermediates, options=opts
        )
        cached = self._cache.get(cache_key)
        if cached is not None:
            return cached, None

        if consume_user_quota:
            user_decision = self._budget.check_and_consume_user_quota(
                user_key=user_key,
                tier=user_tier,
                endpoint_group="route",
                debug_override=debug_override,
            )
            if not user_decision.allowed:
                return [], user_decision.reason or "user_quota"

        routing = self._registry.routing
        prov_decision = self._budget.check_and_consume_provider_quota(routing.name)
        primary_err: str | None = None

        if prov_decision.allowed:
            try:
                plans = await routing.compute_routes(
                    origin=origin,
                    destination=destination,
                    intermediates=intermediates,
                    options=opts,
                )
                ranked = label_and_rank_alternatives(plans, preference=opts.preference)
                self._cache.set(cache_key, ranked)
                # Also seed default single-route cache for JourneyService reuse
                if ranked:
                    default_key = build_route_cache_key(
                        origin, destination, intermediates
                    )
                    self._cache.set(default_key, ranked[0])
                return ranked, None
            except ProviderConfigError:
                primary_err = "provider_not_configured"
            except ProviderQuotaExceededError:
                primary_err = "provider_quota"
            except ProviderError as exc:
                logger.warning("Routing provider error: %s", type(exc).__name__)
                primary_err = "provider_unavailable"
        else:
            primary_err = prov_decision.reason or "provider_budget"

        # Try zero-cost Geoapify Routing fallback when configured
        fallback = self._registry.routing_fallback
        if fallback is not None:
            fb_decision = self._budget.check_and_consume_provider_quota(fallback.name)
            if fb_decision.allowed:
                try:
                    fb_plans = await fallback.compute_routes(
                        origin=origin,
                        destination=destination,
                        intermediates=intermediates,
                        options=opts,
                    )
                    ranked_fb = label_and_rank_alternatives(
                        fb_plans, preference=opts.preference
                    )
                    self._cache.set(cache_key, ranked_fb)
                    if ranked_fb:
                        default_key = build_route_cache_key(
                            origin, destination, intermediates
                        )
                        self._cache.set(default_key, ranked_fb[0])
                    return ranked_fb, None
                except ProviderError as exc:
                    logger.warning("Fallback routing error: %s", type(exc).__name__)

        return [], primary_err or "route_unavailable"

    async def compute_cached_route(
        self,
        origin: GeoPoint,
        destination: GeoPoint,
        intermediates: list[GeoPoint] | None = None,
        user_key: str = "local-guest",
        user_tier: str = "guest",
        debug_override: bool = False,
        consume_user_quota: bool = True,
    ) -> tuple[RoutePlan | None, str | None]:
        """Compute a single route with TTL caching, budget guards, and fallback."""
        cache_key = build_route_cache_key(origin, destination, intermediates)
        cached = self._cache.get(cache_key)
        if cached is not None:
            return cached, None

        plans, err = await self.compute_cached_routes(
            origin=origin,
            destination=destination,
            intermediates=intermediates,
            options=RouteOptions(include_alternatives=False),
            user_key=user_key,
            user_tier=user_tier,
            debug_override=debug_override,
            consume_user_quota=consume_user_quota,
        )
        if not plans:
            return None, err
        self._cache.set(cache_key, plans[0])
        return plans[0], None

    async def discover_along_route(
        self,
        origin: GeoPoint,
        destination: GeoPoint,
        categories: list[str],
        user_key: str,
        user_tier: str = "guest",
        debug_override: bool = False,
        route_geometry: list[GeoPoint] | None = None,
        route_id: str | None = None,
        exclude_passed: bool = True,
        max_corridor_samples: int = 4,
        corridor_radius_meters: int = 2000,
        top_k_detours: int = 3,
    ) -> CorridorDiscoveryResult:
        """Compute/use selected route, sample remaining corridor, exclude passed POIs, and compute top-K detours."""
        base_route: RoutePlan | None = None
        if route_geometry and len(route_geometry) >= 2:
            # Use the exact user-selected preview or active remaining route geometry!
            total_m = sum(
                haversine_meters(route_geometry[i], route_geometry[i + 1])
                for i in range(len(route_geometry) - 1)
            )
            base_route = RoutePlan(
                route_id=route_id or "selected-route",
                label="Selected",
                provider=self._registry.routing.name,
                geometry_points=list(route_geometry),
                distance_meters=round(total_m, 1),
                duration_seconds=round(total_m / 11.1, 1),
                steps=[],
                attribution=self._registry.routing.attribution,
                is_advisory=True,
            )
        else:
            base_route, route_err = await self.compute_cached_route(
                origin=origin,
                destination=destination,
                user_key=user_key,
                user_tier=user_tier,
                debug_override=debug_override,
                consume_user_quota=True,
            )
            if base_route is None:
                return CorridorDiscoveryResult(
                    route=None,
                    places=[],
                    detours={},
                    corridor_distances={},
                    provider_used=self._registry.routing.name,
                    attribution=self._registry.routing.attribution,
                    limited_mode=True,
                    limited_reason=route_err or "route_unavailable",
                )

        full_polyline = base_route.geometry_points or [origin, destination]
        user_progress_m, _, _ = project_point_onto_polyline(origin, full_polyline)
        remaining_polyline, user_vertex_idx = slice_remaining_route(
            full_polyline, origin
        )
        preferred_radius_m = max(1, int(corridor_radius_meters))
        # Honor preferred_radius_meters directly as the forward lookahead and max
        # geographic range from live GPS; cap lateral off-route width at 2 km.
        lookahead_m = float(preferred_radius_m)
        lateral_corridor_m = float(min(preferred_radius_m, 2000))
        discovery_radius_m = min(preferred_radius_m, 2000)
        lookahead_polyline = slice_lookahead_route(remaining_polyline, lookahead_m)
        corridor_samples = sample_corridor_points(
            lookahead_polyline, max_samples=max(1, max_corridor_samples - 1)
        )
        # Always include the user's live GPS (origin) first so initial recommendations
        # focus on the starting/current location and combine with upcoming-route stops.
        sample_points: list[GeoPoint] = []
        seen_geohashes: set[str] = set()
        for pt in [origin, *corridor_samples]:
            gh = encode_geohash(pt.latitude, pt.longitude, precision=6)
            if gh not in seen_geohashes:
                seen_geohashes.add(gh)
                sample_points.append(pt)

        all_places: list[CanonicalPlace] = []
        places_provider_used = self._registry.places.name
        places_attribution = self._registry.places.attribution
        limited_mode = False
        limited_reason: str | None = None

        for idx, pt in enumerate(sample_points):
            # At live GPS origin (idx == 0), use full preferred_radius_m and limit=30
            # (matching Explore mode) so starting-area places are never missed!
            sample_radius = preferred_radius_m if idx == 0 else discovery_radius_m
            sample_limit = 30 if idx == 0 else 20
            disc = await self._discovery.discover_nearby(
                center=pt,
                radius_meters=sample_radius,
                categories=categories,
                user_key=user_key,
                user_tier=user_tier,
                debug_override=debug_override,
                # Charge at most 1 user explore slot for the entire corridor request
                consume_user_quota=(idx == 0),
                limit=sample_limit,
            )
            places_provider_used = disc.provider_used
            places_attribution = disc.attribution
            if disc.places:
                all_places.extend(disc.places)
            if disc.limited_mode and not all_places:
                limited_mode = True
                limited_reason = disc.limited_reason

        deduped = deduplicate_places(all_places)
        corridor_distances: dict[str, float] = {}
        along_route_distances: dict[str, float] = {}
        filtered: list[CanonicalPlace] = []
        max_gps_distance_m = float(preferred_radius_m)

        for p in deduped:
            if exclude_passed and not is_place_ahead_on_route(
                p.location,
                full_polyline,
                user_vertex_idx,
                user_progress_meters=user_progress_m,
            ):
                continue
            dist_from_origin = round(haversine_meters(origin, p.location), 1)
            if dist_from_origin > max_gps_distance_m:
                continue
            place_chainage_m, _, _ = project_point_onto_polyline(
                p.location, full_polyline
            )
            dist_to_route = round(
                min_distance_to_polyline_meters(p.location, lookahead_polyline), 1
            )
            if dist_to_route <= lateral_corridor_m:
                corridor_distances[p.place_id] = dist_to_route
                along_route_distances[p.place_id] = max(
                    0.0, round(place_chainage_m - user_progress_m, 1)
                )
                filtered.append(p.model_copy(update={"distance_meters": dist_from_origin}))

        # Pre-sort by closeness to corridor to compute true routing detour only for top K
        filtered.sort(key=lambda p: corridor_distances.get(p.place_id, float("inf")))
        detours: dict[str, tuple[float, float]] = {}

        for candidate in filtered[:top_k_detours]:
            via_route, _ = await self.compute_cached_route(
                origin=origin,
                destination=destination,
                intermediates=[candidate.location],
                user_key=user_key,
                user_tier=user_tier,
                debug_override=debug_override,
                consume_user_quota=False,
            )
            if via_route is not None:
                extra_sec = max(0.0, via_route.duration_seconds - base_route.duration_seconds)
                extra_m = max(0.0, via_route.distance_meters - base_route.distance_meters)
                detours[candidate.place_id] = (round(extra_sec / 60.0, 1), round(extra_m, 1))

        combined_attribution = f"{base_route.attribution} · {places_attribution}"
        return CorridorDiscoveryResult(
            route=base_route,
            places=filtered,
            detours=detours,
            corridor_distances=corridor_distances,
            along_route_distances=along_route_distances,
            provider_used=f"{base_route.provider}+{places_provider_used}",
            attribution=combined_attribution,
            limited_mode=limited_mode,
            limited_reason=limited_reason,
        )
