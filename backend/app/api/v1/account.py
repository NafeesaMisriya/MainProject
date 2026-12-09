"""Account profile, consent, data export, and account deletion endpoints (Phase Z8)."""

from datetime import UTC, datetime
from typing import Annotated

from fastapi import APIRouter, Header, HTTPException, Request, status
from sqlalchemy import func, select

from app.core.auth import AuthPrincipal, resolve_principal
from app.models.journey import Journey
from app.models.place import RecommendationFeedback, SavedPlace
from app.models.user import ConsentRecord, User, UserPreference
from app.schemas.account import (
    AccountDataExportResponse,
    AccountProfileResponse,
    ConsentRequest,
    ConsentResponse,
    DeleteAccountRequest,
    DeleteAccountResponse,
    ExportedConsent,
    ExportedSavedPlace,
    QuotaLimitsSchema,
)
from app.schemas.preferences import DEFAULT_CATEGORIES, UserPreferencesSchema

router = APIRouter(tags=["account-privacy"])

AuthHeader = Annotated[str | None, Header()]
ClientIdHeader = Annotated[str | None, Header()]


def _user_lookup_key(principal: AuthPrincipal) -> str:
    return principal.firebase_uid or principal.user_key


async def _get_user(session, principal: AuthPrincipal) -> User | None:
    key = _user_lookup_key(principal)
    stmt = select(User).where(User.firebase_uid == key)
    return (await session.execute(stmt)).scalar_one_or_none()


async def _get_or_create_user(session, principal: AuthPrincipal) -> User:
    user = await _get_user(session, principal)
    if user is None:
        user = User(
            firebase_uid=_user_lookup_key(principal),
            display_name=principal.display_name,
            tier=principal.tier,
        )
        session.add(user)
        await session.flush()
    else:
        user.tier = principal.tier
        if principal.display_name:
            user.display_name = principal.display_name
        user.last_seen_at = datetime.now(UTC)
    return user


def _quotas_for_tier(request: Request, tier: str) -> QuotaLimitsSchema:
    s = request.app.state.settings
    if tier == "user":
        return QuotaLimitsSchema(
            daily_explore_limit=s.user_daily_explore_limit,
            daily_route_limit=s.user_daily_route_limit,
            daily_search_limit=s.user_daily_search_limit,
        )
    return QuotaLimitsSchema(
        daily_explore_limit=s.guest_daily_explore_limit,
        daily_route_limit=s.guest_daily_route_limit,
        daily_search_limit=s.guest_daily_search_limit,
    )


@router.get("/account/me", response_model=AccountProfileResponse)
async def get_account_profile(
    request: Request,
    authorization: AuthHeader = None,
    x_routewise_client_id: ClientIdHeader = None,
) -> AccountProfileResponse:
    principal = await resolve_principal(
        request, authorization=authorization, client_id=x_routewise_client_id
    )
    required_ver = request.app.state.settings.privacy_policy_version
    consent_accepted = False
    consent_at: datetime | None = None

    async with request.app.state.session_factory() as session:
        user = await _get_user(session, principal)
        if user is not None:
            stmt = (
                select(ConsentRecord)
                .where(
                    ConsentRecord.user_id == user.id,
                    ConsentRecord.policy_version == required_ver,
                )
                .order_by(ConsentRecord.accepted_at.desc())
                .limit(1)
            )
            record = (await session.execute(stmt)).scalar_one_or_none()
            if record is not None:
                consent_accepted = True
                consent_at = record.accepted_at

    return AccountProfileResponse(
        user_key=principal.user_key,
        tier=principal.tier,
        is_authenticated=principal.is_authenticated,
        display_name=principal.display_name,
        policy_version=required_ver,
        consent_accepted=consent_accepted,
        consent_accepted_at=consent_at,
        quotas=_quotas_for_tier(request, principal.tier),
    )


@router.post("/consent", response_model=ConsentResponse)
async def record_consent(
    payload: ConsentRequest,
    request: Request,
    authorization: AuthHeader = None,
    x_routewise_client_id: ClientIdHeader = None,
) -> ConsentResponse:
    principal = await resolve_principal(
        request, authorization=authorization, client_id=x_routewise_client_id
    )
    required_ver = request.app.state.settings.privacy_policy_version

    async with request.app.state.session_factory() as session:
        user = await _get_or_create_user(session, principal)
        record = ConsentRecord(
            user_id=user.id,
            policy_version=payload.policy_version,
        )
        session.add(record)
        await session.commit()
        await session.refresh(record)
        return ConsentResponse(
            policy_version=record.policy_version,
            required_policy_version=required_ver,
            accepted=True,
            accepted_at=record.accepted_at,
        )


@router.get("/consent", response_model=ConsentResponse)
async def get_consent_status(
    request: Request,
    authorization: AuthHeader = None,
    x_routewise_client_id: ClientIdHeader = None,
) -> ConsentResponse:
    principal = await resolve_principal(
        request, authorization=authorization, client_id=x_routewise_client_id
    )
    required_ver = request.app.state.settings.privacy_policy_version

    async with request.app.state.session_factory() as session:
        user = await _get_user(session, principal)
        if user is None:
            return ConsentResponse(
                policy_version="",
                required_policy_version=required_ver,
                accepted=False,
                accepted_at=None,
            )
        stmt = (
            select(ConsentRecord)
            .where(ConsentRecord.user_id == user.id)
            .order_by(ConsentRecord.accepted_at.desc())
            .limit(1)
        )
        record = (await session.execute(stmt)).scalar_one_or_none()
        if record is None:
            return ConsentResponse(
                policy_version="",
                required_policy_version=required_ver,
                accepted=False,
                accepted_at=None,
            )
        return ConsentResponse(
            policy_version=record.policy_version,
            required_policy_version=required_ver,
            accepted=record.policy_version == required_ver,
            accepted_at=record.accepted_at,
        )


@router.get("/account/export", response_model=AccountDataExportResponse)
async def export_account_data(
    request: Request,
    authorization: AuthHeader = None,
    x_routewise_client_id: ClientIdHeader = None,
) -> AccountDataExportResponse:
    """Export all stored user data (Rule 9). No location history is stored."""
    principal = await resolve_principal(
        request, authorization=authorization, client_id=x_routewise_client_id
    )
    async with request.app.state.session_factory() as session:
        user = await _get_user(session, principal)
        if user is None:
            return AccountDataExportResponse(
                exported_at=datetime.now(UTC),
                user_key=principal.user_key,
                tier=principal.tier,
                display_name=principal.display_name,
                location_history_stored=False,
                preferences=UserPreferencesSchema(),
            )

        pref = (
            await session.execute(
                select(UserPreference).where(UserPreference.user_id == user.id)
            )
        ).scalar_one_or_none()
        pref_schema = (
            UserPreferencesSchema(
                categories=list(pref.categories) or list(DEFAULT_CATEGORIES),
                preferred_radius_meters=pref.preferred_radius_meters,
                price_preference=pref.price_preference,
                dietary_preferences=list(pref.dietary_preferences),
                accessibility_needs=list(pref.accessibility_needs),
                voice_alerts_enabled=pref.voice_alerts_enabled,
                alert_frequency=pref.alert_frequency,  # type: ignore[arg-type]
            )
            if pref is not None
            else UserPreferencesSchema()
        )

        consents_rows = (
            await session.execute(
                select(ConsentRecord)
                .where(ConsentRecord.user_id == user.id)
                .order_by(ConsentRecord.accepted_at.desc())
            )
        ).scalars().all()
        saved_rows = (
            await session.execute(
                select(SavedPlace)
                .where(SavedPlace.user_id == user.id)
                .order_by(SavedPlace.created_at.desc())
            )
        ).scalars().all()
        feedback_count = (
            await session.execute(
                select(func.count(RecommendationFeedback.id)).where(
                    RecommendationFeedback.user_id == user.id
                )
            )
        ).scalar_one()
        journeys_count = (
            await session.execute(
                select(func.count(Journey.id)).where(Journey.user_id == user.id)
            )
        ).scalar_one()

        return AccountDataExportResponse(
            exported_at=datetime.now(UTC),
            user_key=principal.user_key,
            tier=principal.tier,
            display_name=user.display_name or principal.display_name,
            location_history_stored=False,
            preferences=pref_schema,
            consents=[
                ExportedConsent(
                    policy_version=c.policy_version, accepted_at=c.accepted_at
                )
                for c in consents_rows
            ],
            saved_places=[
                ExportedSavedPlace(
                    place_id=p.place_id,
                    name=p.name,
                    category=p.category,
                    collection=p.collection,
                    created_at=p.created_at,
                )
                for p in saved_rows
            ],
            feedback_count=int(feedback_count or 0),
            journeys_count=int(journeys_count or 0),
        )


@router.delete("/account/me", response_model=DeleteAccountResponse)
async def delete_account_and_data(
    payload: DeleteAccountRequest,
    request: Request,
    authorization: AuthHeader = None,
    x_routewise_client_id: ClientIdHeader = None,
) -> DeleteAccountResponse:
    """Permanently delete user account and all cascaded data (Rule 9)."""
    if not payload.confirmed:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Account deletion requires explicit confirmation.",
        )

    principal = await resolve_principal(
        request, authorization=authorization, client_id=x_routewise_client_id
    )
    async with request.app.state.session_factory() as session:
        user = await _get_user(session, principal)
        if user is not None:
            await session.delete(user)
            await session.commit()
    return DeleteAccountResponse(deleted=True, user_key=principal.user_key)
