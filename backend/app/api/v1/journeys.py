"""Journey lifecycle and intermediate stop endpoints (Phase 5)."""

from typing import Annotated

from fastapi import APIRouter, Header, HTTPException, Request, status

from app.core.budget import resolve_debug_quota_override
from app.schemas.journey import (
    AddStopRequest,
    JourneyResponse,
    ReorderStopsRequest,
    ReplaceDestinationRequest,
    RerouteJourneyRequest,
    StartJourneyRequest,
    StopActionRequest,
)
from app.services.journey_service import JourneyService

router = APIRouter(prefix="/journeys", tags=["journeys"])

ClientIdHeader = Annotated[str | None, Header()]
DebugOverrideHeader = Annotated[str | None, Header()]


def _get_service(request: Request) -> JourneyService:
    return JourneyService(
        registry=request.app.state.providers,
        budget=request.app.state.budget,
    )


def _debug_override(request: Request, header_value: str | None) -> bool:
    return resolve_debug_quota_override(
        settings=request.app.state.settings,
        header_value=header_value,
    )


@router.post("", response_model=JourneyResponse, status_code=status.HTTP_201_CREATED)
async def start_journey(
    payload: StartJourneyRequest,
    request: Request,
    x_routewise_client_id: ClientIdHeader = None,
    x_routewise_debug_quota_override: DebugOverrideHeader = None,
) -> JourneyResponse:
    service = _get_service(request)
    async with request.app.state.session_factory() as session:
        return await service.start_journey(
            session=session,
            req=payload,
            user_id=x_routewise_client_id or "guest-local",
            debug_override=_debug_override(request, x_routewise_debug_quota_override),
        )


@router.get("/{journey_id}", response_model=JourneyResponse)
async def get_journey(
    journey_id: str,
    request: Request,
) -> JourneyResponse:
    service = _get_service(request)
    try:
        async with request.app.state.session_factory() as session:
            return await service.get_journey(session=session, journey_id=journey_id)
    except LookupError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc


@router.post("/{journey_id}/stops", response_model=JourneyResponse)
async def add_intermediate_stop(
    journey_id: str,
    payload: AddStopRequest,
    request: Request,
    x_routewise_client_id: ClientIdHeader = None,
    x_routewise_debug_quota_override: DebugOverrideHeader = None,
) -> JourneyResponse:
    service = _get_service(request)
    try:
        async with request.app.state.session_factory() as session:
            return await service.add_stop(
                session=session,
                journey_id=journey_id,
                req=payload,
                user_id=x_routewise_client_id or "guest-local",
                debug_override=_debug_override(
                    request, x_routewise_debug_quota_override
                ),
            )
    except LookupError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@router.post("/{journey_id}/stops/{stop_id}/complete", response_model=JourneyResponse)
async def complete_stop(
    journey_id: str,
    stop_id: str,
    payload: StopActionRequest,
    request: Request,
    x_routewise_client_id: ClientIdHeader = None,
    x_routewise_debug_quota_override: DebugOverrideHeader = None,
) -> JourneyResponse:
    service = _get_service(request)
    try:
        async with request.app.state.session_factory() as session:
            return await service.update_stop_status(
                session=session,
                journey_id=journey_id,
                stop_id=stop_id,
                new_status="completed",
                current_location=payload.current_location,
                user_id=x_routewise_client_id or "guest-local",
                debug_override=_debug_override(
                    request, x_routewise_debug_quota_override
                ),
            )
    except LookupError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc


@router.post("/{journey_id}/stops/{stop_id}/skip", response_model=JourneyResponse)
async def skip_stop(
    journey_id: str,
    stop_id: str,
    payload: StopActionRequest,
    request: Request,
    x_routewise_client_id: ClientIdHeader = None,
    x_routewise_debug_quota_override: DebugOverrideHeader = None,
) -> JourneyResponse:
    service = _get_service(request)
    try:
        async with request.app.state.session_factory() as session:
            return await service.update_stop_status(
                session=session,
                journey_id=journey_id,
                stop_id=stop_id,
                new_status="skipped",
                current_location=payload.current_location,
                user_id=x_routewise_client_id or "guest-local",
                debug_override=_debug_override(
                    request, x_routewise_debug_quota_override
                ),
            )
    except LookupError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc


@router.post("/{journey_id}/stops/reorder", response_model=JourneyResponse)
async def reorder_stops(
    journey_id: str,
    payload: ReorderStopsRequest,
    request: Request,
    x_routewise_client_id: ClientIdHeader = None,
    x_routewise_debug_quota_override: DebugOverrideHeader = None,
) -> JourneyResponse:
    service = _get_service(request)
    try:
        async with request.app.state.session_factory() as session:
            return await service.reorder_stops(
                session=session,
                journey_id=journey_id,
                stop_ids=payload.stop_ids,
                current_location=payload.current_location,
                user_id=x_routewise_client_id or "guest-local",
                debug_override=_debug_override(
                    request, x_routewise_debug_quota_override
                ),
            )
    except LookupError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc


@router.post("/{journey_id}/reroute", response_model=JourneyResponse)
async def reroute_journey(
    journey_id: str,
    payload: RerouteJourneyRequest,
    request: Request,
    x_routewise_client_id: ClientIdHeader = None,
    x_routewise_debug_quota_override: DebugOverrideHeader = None,
) -> JourneyResponse:
    service = _get_service(request)
    try:
        async with request.app.state.session_factory() as session:
            return await service.reroute(
                session=session,
                journey_id=journey_id,
                current_location=payload.current_location,
                user_id=x_routewise_client_id or "guest-local",
                debug_override=_debug_override(
                    request, x_routewise_debug_quota_override
                ),
            )
    except LookupError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc


@router.post("/{journey_id}/replace-destination", response_model=JourneyResponse)
async def replace_destination(
    journey_id: str,
    payload: ReplaceDestinationRequest,
    request: Request,
    x_routewise_client_id: ClientIdHeader = None,
    x_routewise_debug_quota_override: DebugOverrideHeader = None,
) -> JourneyResponse:
    service = _get_service(request)
    try:
        async with request.app.state.session_factory() as session:
            return await service.replace_destination(
                session=session,
                journey_id=journey_id,
                req=payload,
                user_id=x_routewise_client_id or "guest-local",
                debug_override=_debug_override(
                    request, x_routewise_debug_quota_override
                ),
            )
    except LookupError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@router.post("/{journey_id}/clear", response_model=JourneyResponse)
async def clear_journey(
    journey_id: str,
    request: Request,
) -> JourneyResponse:
    service = _get_service(request)
    try:
        async with request.app.state.session_factory() as session:
            return await service.clear_journey(session=session, journey_id=journey_id)
    except LookupError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
