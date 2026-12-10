"""Journey lifecycle and intermediate stop endpoints (Phase 5 + ownership enforcement)."""

from typing import Annotated

from fastapi import APIRouter, Header, HTTPException, Query, Request, status
from sqlalchemy import select

from app.core.auth import AuthPrincipal, resolve_principal
from app.core.budget import resolve_debug_quota_override
from app.models.user import User
from app.schemas.common import GeoPoint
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

AuthHeader = Annotated[str | None, Header()]
ClientIdHeader = Annotated[str | None, Header()]
DebugOverrideHeader = Annotated[str | None, Header()]


def _get_service(request: Request) -> JourneyService:
    return JourneyService(
        registry=request.app.state.providers,
        budget=request.app.state.budget,
        cache=request.app.state.cache,
    )


def _debug_override(request: Request, header_value: str | None) -> bool:
    return resolve_debug_quota_override(
        settings=request.app.state.settings,
        header_value=header_value,
    )


async def _get_user(session, principal: AuthPrincipal) -> User | None:
    return (
        await session.execute(
            select(User).where(User.firebase_uid == principal.db_identity_key)
        )
    ).scalar_one_or_none()


async def _get_or_create_user(session, principal: AuthPrincipal) -> User:
    user = await _get_user(session, principal)
    if user is None:
        user = User(
            firebase_uid=principal.db_identity_key,
            display_name=principal.display_name,
            tier=principal.tier,
        )
        session.add(user)
        await session.flush()
    return user


@router.post("", response_model=JourneyResponse, status_code=status.HTTP_201_CREATED)
async def start_journey(
    payload: StartJourneyRequest,
    request: Request,
    authorization: AuthHeader = None,
    x_routewise_client_id: ClientIdHeader = None,
    x_routewise_debug_quota_override: DebugOverrideHeader = None,
) -> JourneyResponse:
    principal = await resolve_principal(
        request, authorization=authorization, client_id=x_routewise_client_id
    )
    service = _get_service(request)
    async with request.app.state.session_factory() as session:
        user = await _get_or_create_user(session, principal)
        return await service.start_journey(
            session=session,
            req=payload,
            owner_user_id=user.id,
            user_id=principal.user_key,
            user_tier=principal.tier,
            debug_override=_debug_override(request, x_routewise_debug_quota_override),
        )


@router.get("/{journey_id}", response_model=JourneyResponse)
async def get_journey(
    journey_id: str,
    request: Request,
    authorization: AuthHeader = None,
    x_routewise_client_id: ClientIdHeader = None,
) -> JourneyResponse:
    principal = await resolve_principal(
        request, authorization=authorization, client_id=x_routewise_client_id
    )
    service = _get_service(request)
    try:
        async with request.app.state.session_factory() as session:
            user = await _get_user(session, principal)
            return await service.get_journey(
                session=session,
                journey_id=journey_id,
                owner_user_id=user.id if user is not None else None,
            )
    except LookupError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc


@router.post("/{journey_id}/stops", response_model=JourneyResponse)
async def add_intermediate_stop(
    journey_id: str,
    payload: AddStopRequest,
    request: Request,
    authorization: AuthHeader = None,
    x_routewise_client_id: ClientIdHeader = None,
    x_routewise_debug_quota_override: DebugOverrideHeader = None,
) -> JourneyResponse:
    principal = await resolve_principal(
        request, authorization=authorization, client_id=x_routewise_client_id
    )
    service = _get_service(request)
    try:
        async with request.app.state.session_factory() as session:
            user = await _get_user(session, principal)
            return await service.add_stop(
                session=session,
                journey_id=journey_id,
                req=payload,
                owner_user_id=user.id if user is not None else None,
                user_id=principal.user_key,
                user_tier=principal.tier,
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
    authorization: AuthHeader = None,
    x_routewise_client_id: ClientIdHeader = None,
    x_routewise_debug_quota_override: DebugOverrideHeader = None,
) -> JourneyResponse:
    principal = await resolve_principal(
        request, authorization=authorization, client_id=x_routewise_client_id
    )
    service = _get_service(request)
    try:
        async with request.app.state.session_factory() as session:
            user = await _get_user(session, principal)
            return await service.update_stop_status(
                session=session,
                journey_id=journey_id,
                stop_id=stop_id,
                new_status="completed",
                current_location=payload.current_location,
                owner_user_id=user.id if user is not None else None,
                user_id=principal.user_key,
                user_tier=principal.tier,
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
    authorization: AuthHeader = None,
    x_routewise_client_id: ClientIdHeader = None,
    x_routewise_debug_quota_override: DebugOverrideHeader = None,
) -> JourneyResponse:
    principal = await resolve_principal(
        request, authorization=authorization, client_id=x_routewise_client_id
    )
    service = _get_service(request)
    try:
        async with request.app.state.session_factory() as session:
            user = await _get_user(session, principal)
            return await service.update_stop_status(
                session=session,
                journey_id=journey_id,
                stop_id=stop_id,
                new_status="skipped",
                current_location=payload.current_location,
                owner_user_id=user.id if user is not None else None,
                user_id=principal.user_key,
                user_tier=principal.tier,
                debug_override=_debug_override(
                    request, x_routewise_debug_quota_override
                ),
            )
    except LookupError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc


@router.delete("/{journey_id}/stops/{stop_id}", response_model=JourneyResponse)
async def remove_stop(
    journey_id: str,
    stop_id: str,
    request: Request,
    lat: float | None = Query(default=None, ge=-90.0, le=90.0),
    lng: float | None = Query(default=None, ge=-180.0, le=180.0),
    authorization: AuthHeader = None,
    x_routewise_client_id: ClientIdHeader = None,
    x_routewise_debug_quota_override: DebugOverrideHeader = None,
) -> JourneyResponse:
    principal = await resolve_principal(
        request, authorization=authorization, client_id=x_routewise_client_id
    )
    service = _get_service(request)
    current_loc = (
        GeoPoint(latitude=lat, longitude=lng)
        if lat is not None and lng is not None
        else None
    )
    try:
        async with request.app.state.session_factory() as session:
            user = await _get_user(session, principal)
            return await service.remove_stop(
                session=session,
                journey_id=journey_id,
                stop_id=stop_id,
                current_location=current_loc,
                owner_user_id=user.id if user is not None else None,
                user_id=principal.user_key,
                user_tier=principal.tier,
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
    authorization: AuthHeader = None,
    x_routewise_client_id: ClientIdHeader = None,
    x_routewise_debug_quota_override: DebugOverrideHeader = None,
) -> JourneyResponse:
    principal = await resolve_principal(
        request, authorization=authorization, client_id=x_routewise_client_id
    )
    service = _get_service(request)
    try:
        async with request.app.state.session_factory() as session:
            user = await _get_user(session, principal)
            return await service.reorder_stops(
                session=session,
                journey_id=journey_id,
                stop_ids=payload.stop_ids,
                current_location=payload.current_location,
                owner_user_id=user.id if user is not None else None,
                user_id=principal.user_key,
                user_tier=principal.tier,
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
    authorization: AuthHeader = None,
    x_routewise_client_id: ClientIdHeader = None,
    x_routewise_debug_quota_override: DebugOverrideHeader = None,
) -> JourneyResponse:
    principal = await resolve_principal(
        request, authorization=authorization, client_id=x_routewise_client_id
    )
    service = _get_service(request)
    try:
        async with request.app.state.session_factory() as session:
            user = await _get_user(session, principal)
            return await service.reroute(
                session=session,
                journey_id=journey_id,
                current_location=payload.current_location,
                owner_user_id=user.id if user is not None else None,
                user_id=principal.user_key,
                user_tier=principal.tier,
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
    authorization: AuthHeader = None,
    x_routewise_client_id: ClientIdHeader = None,
    x_routewise_debug_quota_override: DebugOverrideHeader = None,
) -> JourneyResponse:
    principal = await resolve_principal(
        request, authorization=authorization, client_id=x_routewise_client_id
    )
    service = _get_service(request)
    try:
        async with request.app.state.session_factory() as session:
            user = await _get_user(session, principal)
            return await service.replace_destination(
                session=session,
                journey_id=journey_id,
                req=payload,
                owner_user_id=user.id if user is not None else None,
                user_id=principal.user_key,
                user_tier=principal.tier,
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
    authorization: AuthHeader = None,
    x_routewise_client_id: ClientIdHeader = None,
) -> JourneyResponse:
    principal = await resolve_principal(
        request, authorization=authorization, client_id=x_routewise_client_id
    )
    service = _get_service(request)
    try:
        async with request.app.state.session_factory() as session:
            user = await _get_user(session, principal)
            return await service.clear_journey(
                session=session,
                journey_id=journey_id,
                owner_user_id=user.id if user is not None else None,
            )
    except LookupError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
