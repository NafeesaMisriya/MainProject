"""Preferences persistence endpoints (GET/PUT /api/v1/preferences)."""

from datetime import UTC, datetime
from typing import Annotated

from fastapi import APIRouter, Header, Request
from sqlalchemy import select

from app.core.auth import AuthPrincipal, resolve_principal
from app.models.user import User, UserPreference
from app.schemas.preferences import DEFAULT_CATEGORIES, UserPreferencesSchema

router = APIRouter(prefix="/preferences", tags=["preferences"])

AuthHeader = Annotated[str | None, Header()]
ClientIdHeader = Annotated[str | None, Header()]


async def _get_or_create_user(session, principal: AuthPrincipal) -> User:
    key = principal.db_identity_key
    stmt = select(User).where(User.firebase_uid == key)
    user = (await session.execute(stmt)).scalar_one_or_none()
    if user is None:
        user = User(
            firebase_uid=key,
            display_name=principal.display_name,
            tier=principal.tier,
        )
        session.add(user)
        await session.flush()
    return user


def _to_schema(pref: UserPreference | None) -> UserPreferencesSchema:
    if pref is None:
        return UserPreferencesSchema()
    categories = pref.categories if pref.categories else list(DEFAULT_CATEGORIES)
    return UserPreferencesSchema(
        categories=categories,
        preferred_radius_meters=pref.preferred_radius_meters,
        price_preference=pref.price_preference,
        dietary_preferences=pref.dietary_preferences or [],
        accessibility_needs=pref.accessibility_needs or [],
        voice_alerts_enabled=pref.voice_alerts_enabled,
        alert_frequency=pref.alert_frequency,
    )


@router.get("", response_model=UserPreferencesSchema)
async def get_preferences(
    request: Request,
    authorization: AuthHeader = None,
    x_routewise_client_id: ClientIdHeader = None,
) -> UserPreferencesSchema:
    """Return saved user preferences, or sensible defaults if none exist."""
    principal = await resolve_principal(
        request, authorization=authorization, client_id=x_routewise_client_id
    )
    session_factory = request.app.state.session_factory
    async with session_factory() as session:
        user = (
            await session.execute(
                select(User).where(User.firebase_uid == principal.db_identity_key)
            )
        ).scalar_one_or_none()
        if user is None:
            return UserPreferencesSchema()
        pref = (
            await session.execute(
                select(UserPreference).where(UserPreference.user_id == user.id)
            )
        ).scalar_one_or_none()
        return _to_schema(pref)


@router.put("", response_model=UserPreferencesSchema)
async def put_preferences(
    payload: UserPreferencesSchema,
    request: Request,
    authorization: AuthHeader = None,
    x_routewise_client_id: ClientIdHeader = None,
) -> UserPreferencesSchema:
    """Upsert user preferences for the verified user or guest."""
    principal = await resolve_principal(
        request, authorization=authorization, client_id=x_routewise_client_id
    )
    categories = payload.categories if payload.categories else list(DEFAULT_CATEGORIES)
    session_factory = request.app.state.session_factory

    async with session_factory() as session:
        user = await _get_or_create_user(session, principal)
        pref = (
            await session.execute(
                select(UserPreference).where(UserPreference.user_id == user.id)
            )
        ).scalar_one_or_none()

        if pref is None:
            pref = UserPreference(
                user_id=user.id,
                categories=categories,
                preferred_radius_meters=payload.preferred_radius_meters,
                price_preference=payload.price_preference,
                dietary_preferences=list(payload.dietary_preferences),
                accessibility_needs=list(payload.accessibility_needs),
                voice_alerts_enabled=payload.voice_alerts_enabled,
                alert_frequency=payload.alert_frequency,
            )
            session.add(pref)
        else:
            pref.categories = categories
            pref.preferred_radius_meters = payload.preferred_radius_meters
            pref.price_preference = payload.price_preference
            pref.dietary_preferences = list(payload.dietary_preferences)
            pref.accessibility_needs = list(payload.accessibility_needs)
            pref.voice_alerts_enabled = payload.voice_alerts_enabled
            pref.alert_frequency = payload.alert_frequency
            pref.updated_at = datetime.now(UTC)

        await session.commit()
        await session.refresh(pref)
        return _to_schema(pref)

