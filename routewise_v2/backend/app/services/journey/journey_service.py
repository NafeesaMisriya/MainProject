"""Authoritative transactional JourneyService enforcing the Destination Invariant (I-3)."""

from __future__ import annotations

from collections.abc import Sequence

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.errors import AppError, ForbiddenError, NotFoundError
from app.models.journey import Journey, JourneyStop
from app.providers.google_maps.models import LatLngPoint, RouteAlternative
from app.providers.google_maps.routes_client import GoogleRoutesClient

MAX_PENDING_STOPS = 5


class JourneyService:
    """Owns all Journey lifecycle & stopover operations with owner isolation and atomic reroutes."""

    def __init__(self, *, routes_client: GoogleRoutesClient) -> None:
        self._routes = routes_client

    async def _get_owned_journey(
        self,
        session: AsyncSession,
        *,
        journey_id: str,
        user_id: str,
    ) -> Journey:
        journey = (
            await session.execute(select(Journey).where(Journey.id == journey_id))
        ).scalar_one_or_none()
        if journey is None:
            raise NotFoundError("Journey not found.")
        if journey.user_id != user_id:
            raise ForbiddenError("You do not have access to this journey.")
        return journey

    async def get_active_journey(self, session: AsyncSession, *, user_id: str) -> Journey | None:
        stmt = (
            select(Journey)
            .where(Journey.user_id == user_id, Journey.status == "active")
            .order_by(Journey.updated_at.desc())
        )
        return (await session.execute(stmt)).scalars().first()

    async def get_journey(self, session: AsyncSession, *, journey_id: str, user_id: str) -> Journey:
        return await self._get_owned_journey(session, journey_id=journey_id, user_id=user_id)

    async def start_journey(
        self,
        session: AsyncSession,
        *,
        user_id: str,
        user_key: str,
        origin_lat: float,
        origin_lng: float,
        destination_place_id: str | None,
        destination_name: str,
        destination_lat: float,
        destination_lng: float,
        initial_stops: Sequence[dict[str, object]] = (),
        initial_polyline: str | None = None,
        initial_distance_meters: int | None = None,
        initial_duration_seconds: int | None = None,
    ) -> tuple[Journey, RouteAlternative | None]:
        """Create a new active journey for `user_id`, deactivating any older active journey."""
        existing_active = (
            (
                await session.execute(
                    select(Journey).where(Journey.user_id == user_id, Journey.status == "active")
                )
            )
            .scalars()
            .all()
        )
        for old in existing_active:
            old.status = "completed"

        journey = Journey(
            user_id=user_id,
            status="active",
            origin_lat=origin_lat,
            origin_lng=origin_lng,
            original_destination_place_id=destination_place_id,
            original_destination_name=destination_name,
            original_destination_lat=destination_lat,
            original_destination_lng=destination_lng,
            active_target_type="destination",
            active_target_stop_id=None,
            active_target_name=destination_name,
            active_target_lat=destination_lat,
            active_target_lng=destination_lng,
            last_valid_polyline=initial_polyline,
            last_valid_distance_meters=initial_distance_meters,
            last_valid_duration_seconds=initial_duration_seconds,
            stops=[],
        )
        session.add(journey)
        await session.flush()

        for idx, raw_stop in enumerate(initial_stops[:MAX_PENDING_STOPS]):
            stop = JourneyStop(
                journey_id=journey.id,
                place_id=str(raw_stop["place_id"]),
                name=str(raw_stop["name"]),
                category=str(raw_stop.get("category") or "unmapped"),
                latitude=float(raw_stop["latitude"]),  # type: ignore[arg-type]
                longitude=float(raw_stop["longitude"]),  # type: ignore[arg-type]
                position=idx,
                status="pending",
            )
            session.add(stop)
            journey.stops.append(stop)

        await session.flush()
        self._recompute_active_target(journey)

        route: RouteAlternative | None = None
        if not initial_polyline:
            route = await self._compute_journey_route(
                journey,
                origin_lat=origin_lat,
                origin_lng=origin_lng,
                user_key=user_key,
            )
            if route is not None:
                journey.last_valid_polyline = route.encoded_polyline
                journey.last_valid_distance_meters = route.distance_meters
                journey.last_valid_duration_seconds = route.duration_seconds

        await session.flush()
        return journey, route

    async def add_stop(
        self,
        session: AsyncSession,
        *,
        journey_id: str,
        user_id: str,
        user_key: str,
        place_id: str,
        name: str,
        category: str,
        latitude: float,
        longitude: float,
        current_lat: float | None = None,
        current_lng: float | None = None,
    ) -> tuple[Journey, RouteAlternative | None]:
        """Add an intermediate stop WITHOUT modifying original_destination.

        Computes the new route BEFORE persisting the stop so a routing failure
        preserves the last valid journey and route cleanly (transactional invariant).
        """
        journey = await self._get_owned_journey(session, journey_id=journey_id, user_id=user_id)
        pending = [s for s in journey.stops if s.status == "pending"]
        if len(pending) >= MAX_PENDING_STOPS:
            raise AppError(
                f"Maximum of {MAX_PENDING_STOPS} pending stops reached.",
                error_code="max_stops_reached",
                status_code=400,
            )
        if any(s.place_id == place_id and s.status == "pending" for s in journey.stops):
            raise AppError(
                "This place is already planned as a stop on your journey.",
                error_code="duplicate_stop",
                status_code=409,
            )

        origin_lat = current_lat if current_lat is not None else journey.origin_lat
        origin_lng = current_lng if current_lng is not None else journey.origin_lng
        proposed_intermediates = [
            *[LatLngPoint(latitude=s.latitude, longitude=s.longitude) for s in pending],
            LatLngPoint(latitude=latitude, longitude=longitude),
        ]

        # Compute route first; if Google Routes fails, raise BEFORE mutating DB state!
        routes = await self._routes.compute_routes(
            origin=LatLngPoint(latitude=origin_lat, longitude=origin_lng),
            destination=LatLngPoint(
                latitude=journey.original_destination_lat,
                longitude=journey.original_destination_lng,
            ),
            intermediates=proposed_intermediates,
            compute_alternatives=False,
            user_key=user_key,
        )
        if not routes:
            raise AppError(
                "Unable to calculate a route including this stop; your previous route was kept.",
                error_code="reroute_failed",
                status_code=503,
            )
        new_route = routes[0]

        next_pos = max((s.position for s in journey.stops), default=-1) + 1
        stop = JourneyStop(
            journey_id=journey.id,
            place_id=place_id,
            name=name,
            category=category,
            latitude=latitude,
            longitude=longitude,
            position=next_pos,
            status="pending",
        )
        session.add(stop)
        journey.stops.append(stop)
        journey.last_valid_polyline = new_route.encoded_polyline
        journey.last_valid_distance_meters = new_route.distance_meters
        journey.last_valid_duration_seconds = new_route.duration_seconds
        self._recompute_active_target(journey)
        await session.flush()
        return journey, new_route

    async def update_stop_status(
        self,
        session: AsyncSession,
        *,
        journey_id: str,
        stop_id: str,
        user_id: str,
        user_key: str,
        new_status: str,
        current_lat: float | None = None,
        current_lng: float | None = None,
    ) -> tuple[Journey, RouteAlternative | None]:
        journey = await self._get_owned_journey(session, journey_id=journey_id, user_id=user_id)
        target_stop = next((s for s in journey.stops if s.id == stop_id), None)
        if target_stop is None:
            raise NotFoundError("Journey stop not found.")

        target_stop.status = new_status
        self._recompute_active_target(journey)

        route = await self._try_reroute_preserving_last_valid(
            journey,
            origin_lat=current_lat if current_lat is not None else journey.origin_lat,
            origin_lng=current_lng if current_lng is not None else journey.origin_lng,
            user_key=user_key,
        )
        await session.flush()
        return journey, route

    async def remove_stop(
        self,
        session: AsyncSession,
        *,
        journey_id: str,
        stop_id: str,
        user_id: str,
        user_key: str,
        current_lat: float | None = None,
        current_lng: float | None = None,
    ) -> tuple[Journey, RouteAlternative | None]:
        journey = await self._get_owned_journey(session, journey_id=journey_id, user_id=user_id)
        target_stop = next((s for s in journey.stops if s.id == stop_id), None)
        if target_stop is None:
            raise NotFoundError("Journey stop not found.")

        journey.stops.remove(target_stop)
        await session.delete(target_stop)
        self._recompute_active_target(journey)

        route = await self._try_reroute_preserving_last_valid(
            journey,
            origin_lat=current_lat if current_lat is not None else journey.origin_lat,
            origin_lng=current_lng if current_lng is not None else journey.origin_lng,
            user_key=user_key,
        )
        await session.flush()
        return journey, route

    async def reorder_stops(
        self,
        session: AsyncSession,
        *,
        journey_id: str,
        user_id: str,
        user_key: str,
        ordered_stop_ids: Sequence[str],
        current_lat: float | None = None,
        current_lng: float | None = None,
    ) -> tuple[Journey, RouteAlternative | None]:
        journey = await self._get_owned_journey(session, journey_id=journey_id, user_id=user_id)
        by_id = {s.id: s for s in journey.stops}
        for pos, sid in enumerate(ordered_stop_ids):
            if sid in by_id:
                by_id[sid].position = pos
        journey.stops.sort(key=lambda s: s.position)
        self._recompute_active_target(journey)

        route = await self._try_reroute_preserving_last_valid(
            journey,
            origin_lat=current_lat if current_lat is not None else journey.origin_lat,
            origin_lng=current_lng if current_lng is not None else journey.origin_lng,
            user_key=user_key,
        )
        await session.flush()
        return journey, route

    async def replace_destination(
        self,
        session: AsyncSession,
        *,
        journey_id: str,
        user_id: str,
        user_key: str,
        destination_place_id: str | None,
        destination_name: str,
        destination_lat: float,
        destination_lng: float,
        current_lat: float | None = None,
        current_lng: float | None = None,
    ) -> tuple[Journey, RouteAlternative | None]:
        """Explicit user-confirmed destination replacement."""
        journey = await self._get_owned_journey(session, journey_id=journey_id, user_id=user_id)
        origin_lat = current_lat if current_lat is not None else journey.origin_lat
        origin_lng = current_lng if current_lng is not None else journey.origin_lng

        routes = await self._routes.compute_routes(
            origin=LatLngPoint(latitude=origin_lat, longitude=origin_lng),
            destination=LatLngPoint(latitude=destination_lat, longitude=destination_lng),
            compute_alternatives=False,
            user_key=user_key,
        )
        if not routes:
            raise AppError(
                "Unable to compute route to new destination; current journey was preserved.",
                error_code="reroute_failed",
                status_code=503,
            )

        journey.original_destination_place_id = destination_place_id
        journey.original_destination_name = destination_name
        journey.original_destination_lat = destination_lat
        journey.original_destination_lng = destination_lng
        journey.last_valid_polyline = routes[0].encoded_polyline
        journey.last_valid_distance_meters = routes[0].distance_meters
        journey.last_valid_duration_seconds = routes[0].duration_seconds
        self._recompute_active_target(journey)
        await session.flush()
        return journey, routes[0]

    async def clear_journey(
        self, session: AsyncSession, *, journey_id: str, user_id: str
    ) -> Journey:
        journey = await self._get_owned_journey(session, journey_id=journey_id, user_id=user_id)
        journey.status = "cleared"
        await session.flush()
        return journey

    def _recompute_active_target(self, journey: Journey) -> None:
        pending = sorted(
            (s for s in journey.stops if s.status == "pending"),
            key=lambda s: s.position,
        )
        if pending:
            nxt = pending[0]
            journey.active_target_type = "stop"
            journey.active_target_stop_id = nxt.id
            journey.active_target_name = nxt.name
            journey.active_target_lat = nxt.latitude
            journey.active_target_lng = nxt.longitude
        else:
            journey.active_target_type = "destination"
            journey.active_target_stop_id = None
            journey.active_target_name = journey.original_destination_name
            journey.active_target_lat = journey.original_destination_lat
            journey.active_target_lng = journey.original_destination_lng

    async def _compute_journey_route(
        self,
        journey: Journey,
        *,
        origin_lat: float,
        origin_lng: float,
        user_key: str,
    ) -> RouteAlternative | None:
        pending = sorted(
            (s for s in journey.stops if s.status == "pending"),
            key=lambda s: s.position,
        )
        intermediates = [LatLngPoint(latitude=s.latitude, longitude=s.longitude) for s in pending]
        routes = await self._routes.compute_routes(
            origin=LatLngPoint(latitude=origin_lat, longitude=origin_lng),
            destination=LatLngPoint(
                latitude=journey.original_destination_lat,
                longitude=journey.original_destination_lng,
            ),
            intermediates=intermediates,
            compute_alternatives=False,
            user_key=user_key,
        )
        return routes[0] if routes else None

    async def _try_reroute_preserving_last_valid(
        self,
        journey: Journey,
        *,
        origin_lat: float,
        origin_lng: float,
        user_key: str,
    ) -> RouteAlternative | None:
        try:
            route = await self._compute_journey_route(
                journey,
                origin_lat=origin_lat,
                origin_lng=origin_lng,
                user_key=user_key,
            )
            if route is not None:
                journey.last_valid_polyline = route.encoded_polyline
                journey.last_valid_distance_meters = route.distance_meters
                journey.last_valid_duration_seconds = route.duration_seconds
            return route
        except AppError:
            return None
