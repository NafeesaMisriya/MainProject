"""Authoritative user lookup and preference/profile loading helpers."""

from __future__ import annotations

from datetime import UTC, datetime, timedelta

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.auth import AuthPrincipal
from app.models.preferences import (
    PlaceSuppression,
    RecommendationFeedback,
    UserActivity,
    UserInterest,
    UserPreferences,
)
from app.models.user import User
from app.services.recommendations.models import (
    ProfileStatus,
    UserInterestProfileInput,
    UserPreferencesInput,
)
from app.services.recommendations.personalisation import (
    InterestEventInput,
    build_interest_profile,
)


async def get_or_create_db_user(session: AsyncSession, principal: AuthPrincipal) -> User:
    """Resolve an authenticated Firebase UID or guest client ID into a persisted User row."""
    if principal.is_authenticated and principal.firebase_uid:
        stmt = select(User).where(User.firebase_uid == principal.firebase_uid)
        user = (await session.execute(stmt)).scalar_one_or_none()
        if user is None:
            user = User(
                firebase_uid=principal.firebase_uid,
                display_name=principal.display_name,
                tier="authenticated",
            )
            session.add(user)
            await session.flush()
        return user

    guest_id = principal.guest_client_id or "local-guest"
    stmt = select(User).where(User.guest_client_id == guest_id)
    user = (await session.execute(stmt)).scalar_one_or_none()
    if user is None:
        user = User(
            guest_client_id=guest_id,
            display_name="Guest Traveler",
            tier="guest",
        )
        session.add(user)
        await session.flush()
    return user


async def get_or_create_preferences(session: AsyncSession, user_id: str) -> UserPreferences:
    prefs = (
        await session.execute(select(UserPreferences).where(UserPreferences.user_id == user_id))
    ).scalar_one_or_none()
    if prefs is None:
        prefs = UserPreferences(
            user_id=user_id,
            preferred_categories=["food", "cafes", "travel", "nature", "fuel"],
            excluded_categories=[],
            preferred_cuisines=[],
            dietary_restrictions=[],
        )
        session.add(prefs)
        await session.flush()
    return prefs


def preferences_row_to_input(prefs: UserPreferences) -> UserPreferencesInput:
    return UserPreferencesInput(
        preferred_categories=list(prefs.preferred_categories or []),
        excluded_categories=list(prefs.excluded_categories or []),
        preferred_cuisines=list(prefs.preferred_cuisines or []),
        dietary_restrictions=list(prefs.dietary_restrictions or []),
        strict_dietary=prefs.strict_dietary,
        max_price_level=prefs.max_price_level,
        preferred_radius_meters=prefs.preferred_radius_meters,
        max_detour_minutes=prefs.max_detour_minutes,
        max_detour_meters=prefs.max_detour_meters,
        personalisation_enabled=prefs.personalisation_enabled,
    )


async def load_user_interest_profile(
    session: AsyncSession,
    *,
    user_id: str,
    personalisation_enabled: bool,
    retention_days: int = 180,
) -> UserInterestProfileInput:
    """Build the authoritative Noisy-OR UserInterestProfileInput from persisted rows."""
    if not personalisation_enabled:
        return UserInterestProfileInput(status=ProfileStatus.DISABLED)

    now = datetime.now(UTC)
    cutoff = now - timedelta(days=retention_days)

    try:
        interests = (
            (
                await session.execute(
                    select(UserInterest).where(
                        UserInterest.user_id == user_id,
                        UserInterest.active.is_(True),
                    )
                )
            )
            .scalars()
            .all()
        )
        activities = (
            (
                await session.execute(
                    select(UserActivity).where(
                        UserActivity.user_id == user_id,
                        UserActivity.occurred_at >= cutoff,
                    )
                )
            )
            .scalars()
            .all()
        )
        feedbacks = (
            (
                await session.execute(
                    select(RecommendationFeedback).where(
                        RecommendationFeedback.user_id == user_id,
                        RecommendationFeedback.created_at >= cutoff,
                    )
                )
            )
            .scalars()
            .all()
        )
    except Exception:
        return UserInterestProfileInput(status=ProfileStatus.LOAD_ERROR)

    events: list[InterestEventInput] = []
    for row in interests:
        src = row.sources[0] if row.sources else "manual_interest"
        events.append(
            InterestEventInput(
                event_type="explicit_interest",
                source=src,
                category=row.category,
                subcategory=row.subcategory or None,
                occurred_at=_ensure_utc(row.last_observed_at),
                dedupe_key=f"manual:{row.category}:{row.subcategory}",
                is_manual_explicit=row.user_confirmed,
            )
        )
    for act in activities:
        events.append(
            InterestEventInput(
                event_type=act.activity_type,
                source=act.source,
                category=act.category,
                subcategory=act.subcategory,
                occurred_at=_ensure_utc(act.occurred_at),
                dedupe_key=act.dedupe_key,
            )
        )
    for fb in feedbacks:
        events.append(
            InterestEventInput(
                event_type=fb.feedback_type,
                source="routewise_feedback",
                category=fb.category,
                subcategory=fb.subcategory,
                occurred_at=_ensure_utc(fb.created_at),
                dedupe_key=f"fb:{fb.feedback_type}:{fb.place_id}:{fb.created_at.date().isoformat()}",
            )
        )

    return build_interest_profile(
        events=events,
        personalisation_enabled=True,
        now=now,
    )


async def load_active_suppressed_place_ids(session: AsyncSession, user_id: str) -> set[str]:
    now = datetime.now(UTC)
    rows = (
        (
            await session.execute(
                select(PlaceSuppression.place_id).where(
                    PlaceSuppression.user_id == user_id,
                    PlaceSuppression.expires_at > now,
                )
            )
        )
        .scalars()
        .all()
    )
    return set(rows)


def _ensure_utc(dt: datetime) -> datetime:
    if dt.tzinfo is None:
        return dt.replace(tzinfo=UTC)
    return dt
