"""Unified Discovery & Recommendation Orchestrator (Explore + Destination modes)."""

from __future__ import annotations

from collections.abc import Sequence
from datetime import UTC, datetime

from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.errors import AppError
from app.models.journey import Journey
from app.providers.google_maps.maps_places_client import GooglePlacesClient
from app.providers.google_maps.models import LatLngPoint, NormalizedPlace
from app.providers.google_maps.polyline import (
    decode_polyline,
    haversine_meters,
    project_point_onto_polyline,
    sample_polyline_ahead,
)
from app.providers.google_maps.routes_client import GoogleRoutesClient
from app.services.recommendations.engine import evaluate_recommendations
from app.services.recommendations.models import (
    CandidateInput,
    MovementState,
    ProfileStatus,
    RecommendationDecision,
    SelectionOutcome,
    TravelMode,
)
from app.services.recommendations.taxonomy import (
    CATEGORY_TO_SEARCH_QUERY,
    DEFAULT_EXPLORE_CATEGORIES,
    google_types_for_categories,
    normalize_category_and_sub,
)
from app.services.user_service import (
    get_or_create_preferences,
    load_active_suppressed_place_ids,
    load_user_interest_profile,
    preferences_row_to_input,
)


class DiscoveryResult(BaseModel):
    decision: RecommendationDecision
    limited_mode: bool = False
    notice: str | None = None
    discovery_source: str = "google_places_new"
    detour_method: str | None = None
    candidates_fetched: int = 0
    enriched_count: int = 0
    active_categories: list[str] = Field(default_factory=list)


class DiscoveryService:
    """Authoritative orchestrator bridging Google Places/Routes with the canonical engine."""

    def __init__(
        self,
        *,
        places_client: GooglePlacesClient,
        routes_client: GoogleRoutesClient,
    ) -> None:
        self._places = places_client
        self._routes = routes_client

    async def recommend(
        self,
        *,
        session: AsyncSession,
        user_id: str,
        user_key: str,
        latitude: float,
        longitude: float,
        mode: TravelMode = TravelMode.EXPLORE,
        movement_state: MovementState = MovementState.STATIONARY,
        focus_category: str | None = None,
        dietary_filter: str | None = None,
        encoded_polyline: str | None = None,
        destination_lat: float | None = None,
        destination_lng: float | None = None,
        base_route_distance_meters: int | None = None,
        base_route_duration_seconds: int | None = None,
        local_hour: int | None = None,
        heading_deg: float | None = None,
        speed_mps: float | None = None,
        currently_selected_place_id: str | None = None,
        recent_announced_categories: Sequence[str] = (),
        enrich_top_n: int = 3,
        max_results: int = 12,
    ) -> DiscoveryResult:
        prefs_row = await get_or_create_preferences(session, user_id)
        prefs = preferences_row_to_input(prefs_row)

        if focus_category and focus_category.strip():
            norm_cat, _ = normalize_category_and_sub(focus_category)
            if norm_cat != "unmapped":
                prefs = prefs.model_copy(update={"preferred_categories": [norm_cat]})
        if dietary_filter and dietary_filter.strip():
            diets = sorted({*prefs.dietary_restrictions, dietary_filter.strip().lower()})
            prefs = prefs.model_copy(update={"dietary_restrictions": diets, "strict_dietary": True})

        profile = await load_user_interest_profile(
            session,
            user_id=user_id,
            personalisation_enabled=prefs.personalisation_enabled,
        )
        suppressed_ids = await load_active_suppressed_place_ids(session, user_id)
        completed_or_planned_ids = await self._load_active_journey_place_ids(session, user_id)

        active_cats = [
            normalize_category_and_sub(c)[0] for c in prefs.preferred_categories if c.strip()
        ]
        active_cats = [c for c in active_cats if c != "unmapped"]
        if not active_cats:
            active_cats = list(DEFAULT_EXPLORE_CATEGORIES)

        hour = local_hour if local_hour is not None else datetime.now(UTC).hour
        route_points = decode_polyline(encoded_polyline) if encoded_polyline else []
        is_destination_mode = mode != TravelMode.EXPLORE and len(route_points) >= 2

        limited_mode = False
        notice: str | None = None
        raw_places: list[NormalizedPlace] = []
        detour_method: str | None = None

        try:
            if is_destination_mode:
                raw_places = await self._discover_along_route(
                    encoded_polyline=encoded_polyline or "",
                    route_points=route_points,
                    latitude=latitude,
                    longitude=longitude,
                    categories=active_cats,
                    preferred_radius_meters=prefs.preferred_radius_meters,
                    user_key=user_key,
                )
            else:
                raw_places = await self._discover_explore_nearby(
                    latitude=latitude,
                    longitude=longitude,
                    preferred_radius_meters=prefs.preferred_radius_meters,
                    categories=active_cats,
                    user_key=user_key,
                )
        except AppError as exc:
            limited_mode = True
            notice = exc.message
            raw_places = []

        if not raw_places:
            empty_decision = evaluate_recommendations(
                candidates=[],
                mode=TravelMode.EXPLORE if not is_destination_mode else mode,
                preferences=prefs,
                interest_profile=profile,
                local_hour=hour,
                movement_state=movement_state,
            )
            return DiscoveryResult(
                decision=empty_decision,
                limited_mode=limited_mode,
                notice=notice,
                candidates_fetched=0,
                active_categories=active_cats,
            )

        # Compute spatial metrics (separate GPS distance, corridor distance, along-route ahead)
        user_chainage = 0.0
        if is_destination_mode:
            _, user_chainage, _ = project_point_onto_polyline(latitude, longitude, route_points)

        candidates: list[CandidateInput] = []
        for place in raw_places:
            gps_dist = haversine_meters(latitude, longitude, place.latitude, place.longitude)
            corridor_dist: float | None = None
            along_route: float | None = None
            if is_destination_mode:
                perp, place_chainage, _ = project_point_onto_polyline(
                    place.latitude, place.longitude, route_points
                )
                corridor_dist = perp
                along_route = place_chainage - user_chainage

            candidates.append(
                CandidateInput(
                    place=place,
                    gps_distance_meters=gps_dist,
                    corridor_distance_meters=corridor_dist,
                    along_route_meters=along_route,
                    is_completed_or_planned=(place.place_id in completed_or_planned_ids),
                    is_suppressed=(place.place_id in suppressed_ids),
                )
            )

        # Preliminary pass to shortlist top candidates for enrichment & exact road detours
        pre_decision = evaluate_recommendations(
            candidates=candidates,
            mode=mode if is_destination_mode else TravelMode.EXPLORE,
            preferences=prefs,
            interest_profile=profile,
            local_hour=hour,
            movement_state=movement_state,
            user_lat=latitude,
            user_lng=longitude,
            user_heading_deg=heading_deg,
            user_speed_mps=speed_mps,
            max_results=max(max_results, 12),
        )

        # Enrich shortlisted top-N candidates with PLACE_DETAILS_ENRICHED (Enterprise budget-safe)
        enriched_map: dict[str, NormalizedPlace] = {}
        shortlist_ids = [r.place.place_id for r in pre_decision.recommendations[:enrich_top_n]]
        for pid in shortlist_ids:
            try:
                enriched_map[pid] = await self._places.get_place_details(
                    pid, enriched=True, user_key=user_key
                )
            except AppError:
                break  # Stop enriching gracefully if quota or key limit reached

        # Exact road-network detours (computeRouteMatrix with computeRoutes fallback)
        detour_map = {}
        if (
            is_destination_mode
            and destination_lat is not None
            and destination_lng is not None
            and base_route_distance_meters is not None
            and base_route_duration_seconds is not None
            and pre_decision.recommendations
        ):
            shortlist_places = [r.place for r in pre_decision.recommendations[:12]]
            detour_map = await self._routes.compute_exact_detours(
                origin=LatLngPoint(latitude=latitude, longitude=longitude),
                destination=LatLngPoint(latitude=destination_lat, longitude=destination_lng),
                base_distance_meters=base_route_distance_meters,
                base_duration_seconds=base_route_duration_seconds,
                candidates=shortlist_places,
                user_key=user_key,
            )
            if detour_map:
                detour_method = next(iter(detour_map.values())).method

        # Merge enriched details and exact detours back into candidates, then run canonical engine
        final_candidates: list[CandidateInput] = []
        for cand in candidates:
            pid = cand.place.place_id
            updated_place = enriched_map.get(pid, cand.place)
            detour = detour_map.get(pid)
            final_candidates.append(
                cand.model_copy(
                    update={
                        "place": updated_place,
                        "detour_distance_meters": (
                            detour.detour_distance_meters if detour else cand.detour_distance_meters
                        ),
                        "detour_duration_seconds": (
                            detour.detour_duration_seconds
                            if detour
                            else cand.detour_duration_seconds
                        ),
                        "leg_to_place_seconds": (
                            detour.leg_to_place_seconds if detour else cand.leg_to_place_seconds
                        ),
                    }
                )
            )

        decision = evaluate_recommendations(
            candidates=final_candidates,
            mode=mode if is_destination_mode else TravelMode.EXPLORE,
            preferences=prefs,
            interest_profile=profile,
            local_hour=hour,
            movement_state=movement_state,
            user_lat=latitude,
            user_lng=longitude,
            user_heading_deg=heading_deg,
            user_speed_mps=speed_mps,
            currently_selected_place_id=currently_selected_place_id,
            recent_announced_categories=recent_announced_categories,
            max_results=max_results,
        )

        return DiscoveryResult(
            decision=decision,
            limited_mode=limited_mode,
            notice=notice,
            detour_method=detour_method,
            candidates_fetched=len(raw_places),
            enriched_count=len(enriched_map),
            active_categories=active_cats,
        )

    async def _discover_explore_nearby(
        self,
        *,
        latitude: float,
        longitude: float,
        preferred_radius_meters: int,
        categories: Sequence[str],
        user_key: str,
    ) -> list[NormalizedPlace]:
        """Adaptive Explore widening capped strictly at min(10 km, preferred_radius_meters)."""
        r_cap = float(min(10_000, max(500, preferred_radius_meters)))
        radius = min(1500.0, r_cap)
        included_types = google_types_for_categories(categories)

        collected: dict[str, NormalizedPlace] = {}
        for _ in range(3):
            batch = await self._places.search_nearby(
                latitude=latitude,
                longitude=longitude,
                radius_meters=radius,
                included_types=included_types,
                max_result_count=20,
                user_key=user_key,
            )
            for p in batch:
                collected[p.place_id] = p
            if len(collected) >= 8 or radius >= r_cap:
                break
            radius = min(radius * 2.0, r_cap)
        return list(collected.values())

    async def _discover_along_route(
        self,
        *,
        encoded_polyline: str,
        route_points: Sequence[LatLngPoint],
        latitude: float,
        longitude: float,
        categories: Sequence[str],
        preferred_radius_meters: int,
        user_key: str,
    ) -> list[NormalizedPlace]:
        """Route-aware discovery using Places API Search Along Route (+ fallback sampling)."""
        collected: dict[str, NormalizedPlace] = {}
        queries = [CATEGORY_TO_SEARCH_QUERY.get(c, c) for c in categories[:2]]
        if not queries:
            queries = ["restaurant", "cafe"]

        for q in queries:
            try:
                batch = await self._places.search_text(
                    text_query=q,
                    encoded_polyline=encoded_polyline,
                    max_result_count=15,
                    user_key=user_key,
                )
                for p in batch:
                    collected[p.place_id] = p
            except AppError:
                continue

        if collected:
            return list(collected.values())

        # Bounded polyline sampling fallback if Search Along Route returned empty
        _, user_s, _ = project_point_onto_polyline(latitude, longitude, route_points)
        samples = sample_polyline_ahead(route_points, user_s, max_samples=2)
        included_types = google_types_for_categories(categories)
        sample_radius = float(min(preferred_radius_meters, 2500))
        for pt in samples:
            batch = await self._places.search_nearby(
                latitude=pt.latitude,
                longitude=pt.longitude,
                radius_meters=sample_radius,
                included_types=included_types,
                max_result_count=12,
                user_key=user_key,
            )
            for p in batch:
                collected[p.place_id] = p
        return list(collected.values())

    async def _load_active_journey_place_ids(self, session: AsyncSession, user_id: str) -> set[str]:
        stmt = select(Journey).where(Journey.user_id == user_id, Journey.status == "active")
        journeys = (await session.execute(stmt)).scalars().all()
        ids: set[str] = set()
        for j in journeys:
            if j.original_destination_place_id:
                ids.add(j.original_destination_place_id)
            for stop in j.stops:
                ids.add(stop.place_id)
        return ids


def empty_decision_placeholder(mode: TravelMode) -> RecommendationDecision:
    return RecommendationDecision(
        mode=mode,
        outcome=SelectionOutcome.NONE,
        profile_status=ProfileStatus.EMPTY,
        evaluated_at=datetime.now(UTC),
    )
