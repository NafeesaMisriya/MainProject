"""Journey state machine service enforcing the Destination Invariant (Rule 5)."""

from __future__ import annotations

import json
import logging
from datetime import UTC, datetime
from typing import Literal

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.core.budget import RequestBudgetGuard
from app.core.cache import TTLCache
from app.models.journey import Journey, JourneyStop
from app.schemas.common import GeoPoint
from app.schemas.journey import (
    AddStopRequest,
    JourneyDestination,
    JourneyResponse,
    JourneyStateSchema,
    JourneyStopSchema,
    ReplaceDestinationRequest,
    StartJourneyRequest,
)
from app.schemas.route import RoutePlan
from app.services.providers.base import (
    ProviderConfigError,
    ProviderError,
    ProviderQuotaExceededError,
)
from app.services.providers.registry import ProviderRegistry
from app.services.route_service import build_route_cache_key

logger = logging.getLogger("routewise.journey")

MAX_PENDING_STOPS = 5


def _deserialize_route(raw: str | None) -> RoutePlan | None:
    if not raw:
        return None
    try:
        return RoutePlan.model_validate(json.loads(raw))
    except Exception:
        return None


def _serialize_route(route: RoutePlan | None) -> str | None:
    if route is None:
        return None
    return route.model_dump_json()


def _recompute_active_target(journey: Journey) -> JourneyDestination:
    """Deterministically select the active leg target while preserving original_destination."""
    ordered = sorted(journey.stops, key=lambda s: s.sequence)
    active_stop: JourneyStop | None = None
    for stop in ordered:
        if stop.status in ("active", "pending"):
            if active_stop is None:
                stop.status = "active"
                active_stop = stop
            else:
                stop.status = "pending"

    if active_stop is not None:
        journey.active_target_place_id = active_stop.place_id
        journey.active_target_name = active_stop.name
        return JourneyDestination(
            place_id=active_stop.place_id,
            name=active_stop.name,
            location=GeoPoint(
                latitude=active_stop.latitude,
                longitude=active_stop.longitude,
            ),
        )

    journey.active_target_place_id = journey.original_destination_place_id
    journey.active_target_name = journey.original_destination_name
    return JourneyDestination(
        place_id=journey.original_destination_place_id,
        name=journey.original_destination_name,
        location=GeoPoint(
            latitude=journey.original_destination_lat,
            longitude=journey.original_destination_lng,
        ),
    )


def _to_schema(journey: Journey) -> JourneyStateSchema:
    ordered = sorted(journey.stops, key=lambda s: s.sequence)
    orig = JourneyDestination(
        place_id=journey.original_destination_place_id,
        name=journey.original_destination_name,
        location=GeoPoint(
            latitude=journey.original_destination_lat,
            longitude=journey.original_destination_lng,
        ),
    )
    active_target = _recompute_active_target(journey)
    stops_schema = [
        JourneyStopSchema(
            stop_id=s.id,
            place_id=s.place_id,
            name=s.name,
            location=GeoPoint(latitude=s.latitude, longitude=s.longitude),
            sequence=s.sequence,
            status=s.status,  # type: ignore[arg-type]
        )
        for s in ordered
    ]
    completed_ids = [s.id for s in ordered if s.status == "completed"]
    skipped_ids = [s.id for s in ordered if s.status == "skipped"]
    return JourneyStateSchema(
        journey_id=journey.id,
        mode=journey.mode,  # type: ignore[arg-type]
        original_destination=orig,
        active_target=active_target if journey.status == "active" else None,
        stops=stops_schema,
        completed_stop_ids=completed_ids,
        skipped_stop_ids=skipped_ids,
        status=journey.status,  # type: ignore[arg-type]
    )


class JourneyService:
    """Manages active journeys, intermediate stops, and multi-waypoint routing."""

    def __init__(
        self,
        *,
        registry: ProviderRegistry,
        budget: RequestBudgetGuard,
        cache: TTLCache | None = None,
    ) -> None:
        self._registry = registry
        self._budget = budget
        self._cache = cache

    async def _load_journey(
        self,
        session: AsyncSession,
        journey_id: str,
        *,
        owner_user_id: str | None,
    ) -> Journey:
        stmt = (
            select(Journey)
            .where(Journey.id == journey_id)
            .options(selectinload(Journey.stops))
        )
        result = await session.execute(stmt)
        journey = result.scalar_one_or_none()
        if (
            journey is None
            or owner_user_id is None
            or journey.user_id is None
            or journey.user_id != owner_user_id
        ):
            raise LookupError("Journey not found.")
        return journey

    async def _compute_journey_route(
        self,
        *,
        journey: Journey,
        origin: GeoPoint,
        user_id: str,
        user_tier: Literal["guest", "user"] = "guest",
        debug_override: bool,
    ) -> tuple[RoutePlan | None, bool, str | None]:
        """Recompute multi-waypoint route; preserve last valid route on failure (Rule 5)."""
        last_valid = _deserialize_route(journey.route_polyline)
        routing = self._registry.routing

        ordered_remaining = [
            GeoPoint(latitude=s.latitude, longitude=s.longitude)
            for s in sorted(journey.stops, key=lambda x: x.sequence)
            if s.status in ("active", "pending")
        ]
        destination = GeoPoint(
            latitude=journey.original_destination_lat,
            longitude=journey.original_destination_lng,
        )
        cache_key = build_route_cache_key(
            origin=origin,
            destination=destination,
            intermediates=ordered_remaining or None,
        )
        if self._cache is not None:
            cached_plan = self._cache.get(cache_key)
            if cached_plan is not None:
                journey.route_polyline = _serialize_route(cached_plan)
                return cached_plan, False, None

        user_decision = self._budget.check_and_consume_user_quota(
            user_key=user_id,
            tier=user_tier,
            endpoint_group="route",
            debug_override=debug_override,
        )
        if not user_decision.allowed:
            return last_valid, True, user_decision.reason or "user_quota"

        prov_decision = self._budget.check_and_consume_provider_quota(routing.name)
        primary_reason: str | None = None
        if prov_decision.allowed:
            try:
                plan = await routing.compute_route(
                    origin=origin,
                    destination=destination,
                    intermediates=ordered_remaining or None,
                )
                if self._cache is not None:
                    self._cache.set(cache_key, plan)
                journey.route_polyline = _serialize_route(plan)
                return plan, False, None
            except ProviderConfigError:
                primary_reason = "provider_not_configured"
            except ProviderQuotaExceededError:
                primary_reason = "provider_quota"
            except ProviderError as exc:
                logger.warning(
                    "journey_route_degraded",
                    extra={
                        "extra_fields": {
                            "reason": type(exc).__name__,
                            "journey_id": journey.id,
                        }
                    },
                )
                primary_reason = "provider_error"
        else:
            primary_reason = prov_decision.reason or "provider_budget"

        # Try zero-cost fallback routing provider (e.g. Geoapify) if configured.
        fallback = self._registry.routing_fallback
        if fallback is not None:
            fb_decision = self._budget.check_and_consume_provider_quota(fallback.name)
            if fb_decision.allowed:
                try:
                    fb_plan = await fallback.compute_route(
                        origin=origin,
                        destination=destination,
                        intermediates=ordered_remaining or None,
                    )
                    if self._cache is not None:
                        self._cache.set(cache_key, fb_plan)
                    journey.route_polyline = _serialize_route(fb_plan)
                    return fb_plan, False, None
                except ProviderError as exc:
                    logger.warning(
                        "journey_route_fallback_failed",
                        extra={
                            "extra_fields": {
                                "reason": type(exc).__name__,
                                "journey_id": journey.id,
                            }
                        },
                    )

        return last_valid, True, primary_reason or "provider_error"

    async def start_journey(
        self,
        *,
        session: AsyncSession,
        req: StartJourneyRequest,
        owner_user_id: str,
        user_id: str,
        user_tier: Literal["guest", "user"] = "guest",
        debug_override: bool = False,
    ) -> JourneyResponse:
        journey = Journey(
            user_id=owner_user_id,
            mode=req.mode,
            original_destination_place_id=req.destination.place_id,
            original_destination_name=req.destination.name,
            original_destination_lat=req.destination.location.latitude,
            original_destination_lng=req.destination.location.longitude,
            active_target_place_id=req.destination.place_id,
            active_target_name=req.destination.name,
            status="active",
        )
        journey.stops = []
        session.add(journey)
        await session.flush()

        route, limited, reason = await self._compute_journey_route(
            journey=journey,
            origin=req.origin,
            user_id=user_id,
            user_tier=user_tier,
            debug_override=debug_override,
        )
        await session.commit()
        return JourneyResponse(
            journey=_to_schema(journey),
            route=route,
            limited_mode=limited,
            limited_reason=reason,
        )

    async def get_journey(
        self,
        *,
        session: AsyncSession,
        journey_id: str,
        owner_user_id: str | None,
    ) -> JourneyResponse:
        journey = await self._load_journey(
            session, journey_id, owner_user_id=owner_user_id
        )
        return JourneyResponse(
            journey=_to_schema(journey),
            route=_deserialize_route(journey.route_polyline),
            limited_mode=False,
        )

    async def add_stop(
        self,
        *,
        session: AsyncSession,
        journey_id: str,
        req: AddStopRequest,
        owner_user_id: str | None,
        user_id: str,
        user_tier: Literal["guest", "user"] = "guest",
        debug_override: bool = False,
    ) -> JourneyResponse:
        """Add an intermediate stop WITHOUT modifying original_destination (Rule 5)."""
        journey = await self._load_journey(
            session, journey_id, owner_user_id=owner_user_id
        )
        if journey.status != "active":
            raise ValueError("Cannot add stops to an inactive journey.")

        remaining = [s for s in journey.stops if s.status in ("active", "pending")]
        existing = next((s for s in remaining if s.place_id == req.place_id), None)
        if existing is None:
            if len(remaining) >= MAX_PENDING_STOPS:
                raise ValueError(
                    f"Maximum of {MAX_PENDING_STOPS} pending intermediate stops allowed."
                )
            next_seq = max((s.sequence for s in journey.stops), default=0) + 1
            new_stop = JourneyStop(
                journey_id=journey.id,
                place_id=req.place_id,
                name=req.name,
                latitude=req.location.latitude,
                longitude=req.location.longitude,
                sequence=next_seq,
                status="pending",
            )
            journey.stops.append(new_stop)
            session.add(new_stop)

        _recompute_active_target(journey)
        await session.flush()
        route, limited, reason = await self._compute_journey_route(
            journey=journey,
            origin=req.current_location,
            user_id=user_id,
            user_tier=user_tier,
            debug_override=debug_override,
        )
        await session.commit()
        return JourneyResponse(
            journey=_to_schema(journey),
            route=route,
            limited_mode=limited,
            limited_reason=reason,
        )

    async def update_stop_status(
        self,
        *,
        session: AsyncSession,
        journey_id: str,
        stop_id: str,
        new_status: str,
        current_location: GeoPoint,
        owner_user_id: str | None,
        user_id: str,
        user_tier: Literal["guest", "user"] = "guest",
        debug_override: bool = False,
    ) -> JourneyResponse:
        journey = await self._load_journey(
            session, journey_id, owner_user_id=owner_user_id
        )
        target_stop = next((s for s in journey.stops if s.id == stop_id), None)
        if target_stop is None:
            raise LookupError("Stop not found in journey.")

        target_stop.status = new_status
        if new_status == "completed":
            target_stop.completed_at = datetime.now(UTC)

        _recompute_active_target(journey)
        await session.flush()
        route, limited, reason = await self._compute_journey_route(
            journey=journey,
            origin=current_location,
            user_id=user_id,
            user_tier=user_tier,
            debug_override=debug_override,
        )
        await session.commit()
        return JourneyResponse(
            journey=_to_schema(journey),
            route=route,
            limited_mode=limited,
            limited_reason=reason,
        )

    async def remove_stop(
        self,
        *,
        session: AsyncSession,
        journey_id: str,
        stop_id: str,
        current_location: GeoPoint | None,
        owner_user_id: str | None,
        user_id: str,
        user_tier: Literal["guest", "user"] = "guest",
        debug_override: bool = False,
    ) -> JourneyResponse:
        """Remove an intermediate stop while preserving original_destination (Rule 5)."""
        journey = await self._load_journey(
            session, journey_id, owner_user_id=owner_user_id
        )
        target_stop = next((s for s in journey.stops if s.id == stop_id), None)
        if target_stop is None:
            raise LookupError("Stop not found in journey.")

        journey.stops.remove(target_stop)
        await session.delete(target_stop)
        _recompute_active_target(journey)
        await session.flush()

        route: RoutePlan | None = _deserialize_route(journey.route_polyline)
        limited = False
        reason: str | None = None
        if current_location is not None:
            route, limited, reason = await self._compute_journey_route(
                journey=journey,
                origin=current_location,
                user_id=user_id,
                user_tier=user_tier,
                debug_override=debug_override,
            )
        await session.commit()
        return JourneyResponse(
            journey=_to_schema(journey),
            route=route,
            limited_mode=limited,
            limited_reason=reason,
        )

    async def reorder_stops(
        self,
        *,
        session: AsyncSession,
        journey_id: str,
        stop_ids: list[str],
        current_location: GeoPoint,
        owner_user_id: str | None,
        user_id: str,
        user_tier: Literal["guest", "user"] = "guest",
        debug_override: bool = False,
    ) -> JourneyResponse:
        journey = await self._load_journey(
            session, journey_id, owner_user_id=owner_user_id
        )
        by_id = {s.id: s for s in journey.stops}
        for sid in stop_ids:
            if sid not in by_id:
                raise LookupError(f"Stop {sid} not found in journey.")

        # Re-sequence requested stops first, preserving any others after.
        seq = 1
        seen: set[str] = set()
        for sid in stop_ids:
            by_id[sid].sequence = seq
            seq += 1
            seen.add(sid)
        for s in sorted(journey.stops, key=lambda x: x.sequence):
            if s.id not in seen:
                s.sequence = seq
                seq += 1

        _recompute_active_target(journey)
        await session.flush()
        route, limited, reason = await self._compute_journey_route(
            journey=journey,
            origin=current_location,
            user_id=user_id,
            user_tier=user_tier,
            debug_override=debug_override,
        )
        await session.commit()
        return JourneyResponse(
            journey=_to_schema(journey),
            route=route,
            limited_mode=limited,
            limited_reason=reason,
        )

    async def reroute(
        self,
        *,
        session: AsyncSession,
        journey_id: str,
        current_location: GeoPoint,
        owner_user_id: str | None,
        user_id: str,
        user_tier: Literal["guest", "user"] = "guest",
        debug_override: bool = False,
    ) -> JourneyResponse:
        journey = await self._load_journey(
            session, journey_id, owner_user_id=owner_user_id
        )
        route, limited, reason = await self._compute_journey_route(
            journey=journey,
            origin=current_location,
            user_id=user_id,
            user_tier=user_tier,
            debug_override=debug_override,
        )
        await session.commit()
        return JourneyResponse(
            journey=_to_schema(journey),
            route=route,
            limited_mode=limited,
            limited_reason=reason,
        )

    async def replace_destination(
        self,
        *,
        session: AsyncSession,
        journey_id: str,
        req: ReplaceDestinationRequest,
        owner_user_id: str | None,
        user_id: str,
        user_tier: Literal["guest", "user"] = "guest",
        debug_override: bool = False,
    ) -> JourneyResponse:
        """Explicitly replace original_destination only when confirmed=True (Rule 5)."""
        journey = await self._load_journey(
            session, journey_id, owner_user_id=owner_user_id
        )
        if not req.confirmed:
            raise ValueError(
                "Replacing the original destination requires explicit confirmation."
            )
        journey.original_destination_place_id = req.new_destination.place_id
        journey.original_destination_name = req.new_destination.name
        journey.original_destination_lat = req.new_destination.location.latitude
        journey.original_destination_lng = req.new_destination.location.longitude
        _recompute_active_target(journey)
        await session.flush()

        route, limited, reason = await self._compute_journey_route(
            journey=journey,
            origin=req.current_location,
            user_id=user_id,
            user_tier=user_tier,
            debug_override=debug_override,
        )
        await session.commit()
        return JourneyResponse(
            journey=_to_schema(journey),
            route=route,
            limited_mode=limited,
            limited_reason=reason,
        )

    async def clear_journey(
        self,
        *,
        session: AsyncSession,
        journey_id: str,
        owner_user_id: str | None,
    ) -> JourneyResponse:
        journey = await self._load_journey(
            session, journey_id, owner_user_id=owner_user_id
        )
        journey.status = "cleared"
        await session.commit()
        return JourneyResponse(
            journey=_to_schema(journey),
            route=None,
            limited_mode=False,
        )
