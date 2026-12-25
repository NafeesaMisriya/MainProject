"""Owner-isolated Journey and Stopover endpoints preserving the Destination Invariant."""

from __future__ import annotations

from fastapi import APIRouter, Depends
from pydantic import BaseModel, Field
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.dependencies.auth import get_current_principal
from app.api.dependencies.providers import get_journey_service, get_session
from app.core.auth import AuthPrincipal
from app.models.journey import Journey
from app.providers.google_maps.models import RouteAlternative
from app.services.journey.journey_service import JourneyService
from app.services.user_service import get_or_create_db_user

router = APIRouter(prefix="/journeys", tags=["journeys"])


class StopPayload(BaseModel):
    place_id: str = Field(min_length=2, max_length=160)
    name: str = Field(min_length=1, max_length=200)
    category: str = Field(default="unmapped", max_length=64)
    latitude: float = Field(ge=-90.0, le=90.0)
    longitude: float = Field(ge=-180.0, le=180.0)


class StartJourneyRequest(BaseModel):
    origin_lat: float = Field(ge=-90.0, le=90.0)
    origin_lng: float = Field(ge=-180.0, le=180.0)
    destination_place_id: str | None = Field(default=None, max_length=160)
    destination_name: str = Field(min_length=1, max_length=200)
    destination_lat: float = Field(ge=-90.0, le=90.0)
    destination_lng: float = Field(ge=-180.0, le=180.0)
    initial_stops: list[StopPayload] = Field(default_factory=list, max_length=5)
    initial_polyline: str | None = None
    initial_distance_meters: int | None = Field(default=None, ge=0)
    initial_duration_seconds: int | None = Field(default=None, ge=0)


class AddStopRequest(StopPayload):
    current_lat: float | None = Field(default=None, ge=-90.0, le=90.0)
    current_lng: float | None = Field(default=None, ge=-180.0, le=180.0)


class StopLocationContextRequest(BaseModel):
    current_lat: float | None = Field(default=None, ge=-90.0, le=90.0)
    current_lng: float | None = Field(default=None, ge=-180.0, le=180.0)


class ReorderStopsRequest(StopLocationContextRequest):
    ordered_stop_ids: list[str] = Field(min_length=1, max_length=10)


class ReplaceDestinationRequest(StopLocationContextRequest):
    destination_place_id: str | None = Field(default=None, max_length=160)
    destination_name: str = Field(min_length=1, max_length=200)
    destination_lat: float = Field(ge=-90.0, le=90.0)
    destination_lng: float = Field(ge=-180.0, le=180.0)


class JourneyStopResponse(BaseModel):
    id: str
    place_id: str
    name: str
    category: str
    latitude: float
    longitude: float
    position: int
    status: str


class TargetSummary(BaseModel):
    type: str
    stop_id: str | None = None
    place_id: str | None = None
    name: str
    latitude: float
    longitude: float


class JourneyResponse(BaseModel):
    id: str
    status: str
    origin_lat: float
    origin_lng: float
    original_destination: TargetSummary
    active_target: TargetSummary
    stops: list[JourneyStopResponse]
    completed_stop_ids: list[str]
    skipped_stop_ids: list[str]
    last_valid_polyline: str | None = None
    last_valid_distance_meters: int | None = None
    last_valid_duration_seconds: int | None = None
    route: RouteAlternative | None = None


def _serialize_journey(journey: Journey, route: RouteAlternative | None = None) -> JourneyResponse:
    ordered_stops = sorted(journey.stops, key=lambda s: s.position)
    return JourneyResponse(
        id=journey.id,
        status=journey.status,
        origin_lat=journey.origin_lat,
        origin_lng=journey.origin_lng,
        original_destination=TargetSummary(
            type="destination",
            place_id=journey.original_destination_place_id,
            name=journey.original_destination_name,
            latitude=journey.original_destination_lat,
            longitude=journey.original_destination_lng,
        ),
        active_target=TargetSummary(
            type=journey.active_target_type,
            stop_id=journey.active_target_stop_id,
            name=journey.active_target_name,
            latitude=journey.active_target_lat,
            longitude=journey.active_target_lng,
        ),
        stops=[
            JourneyStopResponse(
                id=s.id,
                place_id=s.place_id,
                name=s.name,
                category=s.category,
                latitude=s.latitude,
                longitude=s.longitude,
                position=s.position,
                status=s.status,
            )
            for s in ordered_stops
        ],
        completed_stop_ids=[s.id for s in ordered_stops if s.status == "completed"],
        skipped_stop_ids=[s.id for s in ordered_stops if s.status == "skipped"],
        last_valid_polyline=journey.last_valid_polyline,
        last_valid_distance_meters=journey.last_valid_distance_meters,
        last_valid_duration_seconds=journey.last_valid_duration_seconds,
        route=route,
    )


@router.post("", response_model=JourneyResponse, status_code=201)
async def start_journey(
    body: StartJourneyRequest,
    principal: AuthPrincipal = Depends(get_current_principal),
    service: JourneyService = Depends(get_journey_service),
    session: AsyncSession = Depends(get_session),
) -> JourneyResponse:
    user = await get_or_create_db_user(session, principal)
    journey, route = await service.start_journey(
        session,
        user_id=user.id,
        user_key=principal.user_key,
        origin_lat=body.origin_lat,
        origin_lng=body.origin_lng,
        destination_place_id=body.destination_place_id,
        destination_name=body.destination_name,
        destination_lat=body.destination_lat,
        destination_lng=body.destination_lng,
        initial_stops=[s.model_dump() for s in body.initial_stops],
        initial_polyline=body.initial_polyline,
        initial_distance_meters=body.initial_distance_meters,
        initial_duration_seconds=body.initial_duration_seconds,
    )
    await session.commit()
    return _serialize_journey(journey, route)


@router.get("/active", response_model=JourneyResponse | None)
async def get_active_journey(
    principal: AuthPrincipal = Depends(get_current_principal),
    service: JourneyService = Depends(get_journey_service),
    session: AsyncSession = Depends(get_session),
) -> JourneyResponse | None:
    user = await get_or_create_db_user(session, principal)
    journey = await service.get_active_journey(session, user_id=user.id)
    await session.commit()
    return _serialize_journey(journey) if journey is not None else None


@router.get("/{journey_id}", response_model=JourneyResponse)
async def get_journey(
    journey_id: str,
    principal: AuthPrincipal = Depends(get_current_principal),
    service: JourneyService = Depends(get_journey_service),
    session: AsyncSession = Depends(get_session),
) -> JourneyResponse:
    user = await get_or_create_db_user(session, principal)
    journey = await service.get_journey(session, journey_id=journey_id, user_id=user.id)
    await session.commit()
    return _serialize_journey(journey)


@router.post("/{journey_id}/stops", response_model=JourneyResponse)
async def add_stop(
    journey_id: str,
    body: AddStopRequest,
    principal: AuthPrincipal = Depends(get_current_principal),
    service: JourneyService = Depends(get_journey_service),
    session: AsyncSession = Depends(get_session),
) -> JourneyResponse:
    user = await get_or_create_db_user(session, principal)
    journey, route = await service.add_stop(
        session,
        journey_id=journey_id,
        user_id=user.id,
        user_key=principal.user_key,
        place_id=body.place_id,
        name=body.name,
        category=body.category,
        latitude=body.latitude,
        longitude=body.longitude,
        current_lat=body.current_lat,
        current_lng=body.current_lng,
    )
    await session.commit()
    return _serialize_journey(journey, route)


@router.post("/{journey_id}/stops/{stop_id}/complete", response_model=JourneyResponse)
async def complete_stop(
    journey_id: str,
    stop_id: str,
    body: StopLocationContextRequest = StopLocationContextRequest(),
    principal: AuthPrincipal = Depends(get_current_principal),
    service: JourneyService = Depends(get_journey_service),
    session: AsyncSession = Depends(get_session),
) -> JourneyResponse:
    user = await get_or_create_db_user(session, principal)
    journey, route = await service.update_stop_status(
        session,
        journey_id=journey_id,
        stop_id=stop_id,
        user_id=user.id,
        user_key=principal.user_key,
        new_status="completed",
        current_lat=body.current_lat,
        current_lng=body.current_lng,
    )
    await session.commit()
    return _serialize_journey(journey, route)


@router.post("/{journey_id}/stops/{stop_id}/skip", response_model=JourneyResponse)
async def skip_stop(
    journey_id: str,
    stop_id: str,
    body: StopLocationContextRequest = StopLocationContextRequest(),
    principal: AuthPrincipal = Depends(get_current_principal),
    service: JourneyService = Depends(get_journey_service),
    session: AsyncSession = Depends(get_session),
) -> JourneyResponse:
    user = await get_or_create_db_user(session, principal)
    journey, route = await service.update_stop_status(
        session,
        journey_id=journey_id,
        stop_id=stop_id,
        user_id=user.id,
        user_key=principal.user_key,
        new_status="skipped",
        current_lat=body.current_lat,
        current_lng=body.current_lng,
    )
    await session.commit()
    return _serialize_journey(journey, route)


@router.delete("/{journey_id}/stops/{stop_id}", response_model=JourneyResponse)
async def remove_stop(
    journey_id: str,
    stop_id: str,
    principal: AuthPrincipal = Depends(get_current_principal),
    service: JourneyService = Depends(get_journey_service),
    session: AsyncSession = Depends(get_session),
) -> JourneyResponse:
    user = await get_or_create_db_user(session, principal)
    journey, route = await service.remove_stop(
        session,
        journey_id=journey_id,
        stop_id=stop_id,
        user_id=user.id,
        user_key=principal.user_key,
    )
    await session.commit()
    return _serialize_journey(journey, route)


@router.post("/{journey_id}/stops/reorder", response_model=JourneyResponse)
async def reorder_stops(
    journey_id: str,
    body: ReorderStopsRequest,
    principal: AuthPrincipal = Depends(get_current_principal),
    service: JourneyService = Depends(get_journey_service),
    session: AsyncSession = Depends(get_session),
) -> JourneyResponse:
    user = await get_or_create_db_user(session, principal)
    journey, route = await service.reorder_stops(
        session,
        journey_id=journey_id,
        user_id=user.id,
        user_key=principal.user_key,
        ordered_stop_ids=body.ordered_stop_ids,
        current_lat=body.current_lat,
        current_lng=body.current_lng,
    )
    await session.commit()
    return _serialize_journey(journey, route)


@router.post("/{journey_id}/replace-destination", response_model=JourneyResponse)
async def replace_destination(
    journey_id: str,
    body: ReplaceDestinationRequest,
    principal: AuthPrincipal = Depends(get_current_principal),
    service: JourneyService = Depends(get_journey_service),
    session: AsyncSession = Depends(get_session),
) -> JourneyResponse:
    user = await get_or_create_db_user(session, principal)
    journey, route = await service.replace_destination(
        session,
        journey_id=journey_id,
        user_id=user.id,
        user_key=principal.user_key,
        destination_place_id=body.destination_place_id,
        destination_name=body.destination_name,
        destination_lat=body.destination_lat,
        destination_lng=body.destination_lng,
        current_lat=body.current_lat,
        current_lng=body.current_lng,
    )
    await session.commit()
    return _serialize_journey(journey, route)


@router.post("/{journey_id}/clear", response_model=JourneyResponse)
async def clear_journey(
    journey_id: str,
    principal: AuthPrincipal = Depends(get_current_principal),
    service: JourneyService = Depends(get_journey_service),
    session: AsyncSession = Depends(get_session),
) -> JourneyResponse:
    user = await get_or_create_db_user(session, principal)
    journey = await service.clear_journey(session, journey_id=journey_id, user_id=user.id)
    await session.commit()
    return _serialize_journey(journey)
