"""User preferences, My Interests profile, saved places, and privacy deletion endpoints."""

from __future__ import annotations

from datetime import UTC, datetime
from typing import Literal

from fastapi import APIRouter, Depends, Query
from pydantic import BaseModel, Field
from sqlalchemy import delete, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.dependencies.auth import get_current_principal
from app.api.dependencies.providers import get_session
from app.core.auth import AuthPrincipal
from app.core.errors import AppError, NotFoundError
from app.models.preferences import (
    PlaceSuppression,
    RecommendationFeedback,
    SavedPlace,
    UserActivity,
    UserInterest,
    UserPreferences,
)
from app.services.recommendations.taxonomy import (
    TAXONOMY,
    is_sensitive_trait,
    normalize_category_and_sub,
)
from app.services.user_service import (
    get_or_create_db_user,
    get_or_create_preferences,
    load_user_interest_profile,
)

router = APIRouter(tags=["preferences-and-interests"])


class PreferencesResponse(BaseModel):
    preferred_categories: list[str]
    excluded_categories: list[str]
    preferred_cuisines: list[str]
    dietary_restrictions: list[str]
    strict_dietary: bool
    max_price_level: int | None
    preferred_radius_meters: int
    max_detour_minutes: int
    max_detour_meters: int
    personalisation_enabled: bool
    proactive_voice_enabled: bool
    onboarding_completed: bool


class PreferencesUpdateRequest(BaseModel):
    preferred_categories: list[str] | None = None
    excluded_categories: list[str] | None = None
    preferred_cuisines: list[str] | None = None
    dietary_restrictions: list[str] | None = None
    strict_dietary: bool | None = None
    max_price_level: int | None = Field(default=None, ge=0, le=4)
    preferred_radius_meters: int | None = Field(default=None, ge=500, le=50000)
    max_detour_minutes: int | None = Field(default=None, ge=1, le=90)
    max_detour_meters: int | None = Field(default=None, ge=250, le=30000)
    personalisation_enabled: bool | None = None
    proactive_voice_enabled: bool | None = None
    onboarding_completed: bool | None = None


class ManualInterestItem(BaseModel):
    category: str
    subcategory: str | None = None
    active: bool = True


class InterestProfileUpdateRequest(BaseModel):
    personalisation_enabled: bool | None = None
    interests: list[ManualInterestItem] | None = None


class InterestNodeResponse(BaseModel):
    category: str
    subcategory: str | None
    score: float
    confidence: float
    sources: list[str]
    active: bool


class InterestProfileResponse(BaseModel):
    personalisation_enabled: bool
    status: str
    profile_confidence: float
    nodes: list[InterestNodeResponse]
    category_negative_penalties: dict[str, float]
    available_taxonomy: dict[str, list[str]]


class SavedPlaceCreateRequest(BaseModel):
    place_id: str = Field(min_length=2, max_length=160)
    label: str = Field(min_length=1, max_length=200)
    category: str = Field(default="unmapped", max_length=64)
    note: str | None = Field(default=None, max_length=300)


class SavedPlaceResponse(BaseModel):
    id: str
    place_id: str
    label: str
    category: str
    note: str | None
    created_at: datetime


@router.get("/preferences", response_model=PreferencesResponse)
async def get_preferences(
    principal: AuthPrincipal = Depends(get_current_principal),
    session: AsyncSession = Depends(get_session),
) -> PreferencesResponse:
    user = await get_or_create_db_user(session, principal)
    prefs = await get_or_create_preferences(session, user.id)
    await session.commit()
    return _prefs_to_response(prefs)


@router.put("/preferences", response_model=PreferencesResponse)
async def update_preferences(
    body: PreferencesUpdateRequest,
    principal: AuthPrincipal = Depends(get_current_principal),
    session: AsyncSession = Depends(get_session),
) -> PreferencesResponse:
    user = await get_or_create_db_user(session, principal)
    prefs = await get_or_create_preferences(session, user.id)

    data = body.model_dump(exclude_unset=True)
    for field_name, value in data.items():
        if field_name in {"preferred_categories", "excluded_categories"} and value is not None:
            cleaned = [
                normalize_category_and_sub(c)[0]
                for c in value
                if isinstance(c, str) and c.strip() and not is_sensitive_trait(c)
            ]
            value = sorted({c for c in cleaned if c != "unmapped"})
        setattr(prefs, field_name, value)

    # Mirror preferred categories into explicit manual interests if onboarding completed
    if body.preferred_categories is not None:
        now = datetime.now(UTC)
        for cat in prefs.preferred_categories:
            existing = (
                await session.execute(
                    select(UserInterest).where(
                        UserInterest.user_id == user.id,
                        UserInterest.category == cat,
                        UserInterest.subcategory == "",
                    )
                )
            ).scalar_one_or_none()
            if existing is None:
                session.add(
                    UserInterest(
                        user_id=user.id,
                        category=cat,
                        subcategory="",
                        score=0.9,
                        confidence=0.9,
                        sources=["manual_interest"],
                        user_confirmed=True,
                        active=True,
                        last_observed_at=now,
                    )
                )
            else:
                existing.active = True
                existing.user_confirmed = True
                existing.last_observed_at = now

    await session.commit()
    return _prefs_to_response(prefs)


@router.get("/interests/profile", response_model=InterestProfileResponse)
async def get_interest_profile(
    principal: AuthPrincipal = Depends(get_current_principal),
    session: AsyncSession = Depends(get_session),
) -> InterestProfileResponse:
    user = await get_or_create_db_user(session, principal)
    prefs = await get_or_create_preferences(session, user.id)
    profile = await load_user_interest_profile(
        session,
        user_id=user.id,
        personalisation_enabled=prefs.personalisation_enabled,
    )
    await session.commit()
    return InterestProfileResponse(
        personalisation_enabled=prefs.personalisation_enabled,
        status=profile.status.value,
        profile_confidence=profile.profile_confidence,
        nodes=[
            InterestNodeResponse(
                category=n.category,
                subcategory=n.subcategory,
                score=n.score,
                confidence=n.confidence,
                sources=n.sources,
                active=n.active,
            )
            for n in profile.nodes
        ],
        category_negative_penalties=profile.category_negative_penalties,
        available_taxonomy={k: list(v) for k, v in TAXONOMY.items()},
    )


@router.put("/interests/profile", response_model=InterestProfileResponse)
async def update_interest_profile(
    body: InterestProfileUpdateRequest,
    principal: AuthPrincipal = Depends(get_current_principal),
    session: AsyncSession = Depends(get_session),
) -> InterestProfileResponse:
    user = await get_or_create_db_user(session, principal)
    prefs = await get_or_create_preferences(session, user.id)

    if body.personalisation_enabled is not None:
        prefs.personalisation_enabled = body.personalisation_enabled

    if body.interests is not None:
        now = datetime.now(UTC)
        for item in body.interests:
            if is_sensitive_trait(item.category) or (
                item.subcategory and is_sensitive_trait(item.subcategory)
            ):
                raise AppError(
                    "Sensitive personal traits cannot be stored as travel interests.",
                    error_code="sensitive_trait_blocked",
                    status_code=400,
                )
            cat, sub = normalize_category_and_sub(item.category, item.subcategory)
            if cat == "unmapped":
                continue
            sub_str = sub or ""
            existing = (
                await session.execute(
                    select(UserInterest).where(
                        UserInterest.user_id == user.id,
                        UserInterest.category == cat,
                        UserInterest.subcategory == sub_str,
                    )
                )
            ).scalar_one_or_none()
            if existing is None:
                if item.active:
                    session.add(
                        UserInterest(
                            user_id=user.id,
                            category=cat,
                            subcategory=sub_str,
                            score=0.9,
                            confidence=0.9,
                            sources=["manual_interest"],
                            user_confirmed=True,
                            active=True,
                            last_observed_at=now,
                        )
                    )
            else:
                existing.active = item.active
                existing.user_confirmed = True
                existing.last_observed_at = now

    await session.flush()
    profile = await load_user_interest_profile(
        session,
        user_id=user.id,
        personalisation_enabled=prefs.personalisation_enabled,
    )
    await session.commit()
    return InterestProfileResponse(
        personalisation_enabled=prefs.personalisation_enabled,
        status=profile.status.value,
        profile_confidence=profile.profile_confidence,
        nodes=[
            InterestNodeResponse(
                category=n.category,
                subcategory=n.subcategory,
                score=n.score,
                confidence=n.confidence,
                sources=n.sources,
                active=n.active,
            )
            for n in profile.nodes
        ],
        category_negative_penalties=profile.category_negative_penalties,
        available_taxonomy={k: list(v) for k, v in TAXONOMY.items()},
    )


@router.delete("/interests/data")
async def delete_interest_data(
    scope: Literal["all", "derived", "imported"] = Query(default="all"),
    principal: AuthPrincipal = Depends(get_current_principal),
    session: AsyncSession = Depends(get_session),
) -> dict[str, str]:
    user = await get_or_create_db_user(session, principal)
    if scope in {"all", "derived"}:
        await session.execute(delete(UserActivity).where(UserActivity.user_id == user.id))
        await session.execute(
            delete(RecommendationFeedback).where(RecommendationFeedback.user_id == user.id)
        )
        await session.execute(delete(PlaceSuppression).where(PlaceSuppression.user_id == user.id))
    if scope == "all":
        await session.execute(delete(UserInterest).where(UserInterest.user_id == user.id))
    await session.commit()
    return {"status": "deleted", "scope": scope}


@router.get("/saved-places", response_model=list[SavedPlaceResponse])
async def list_saved_places(
    principal: AuthPrincipal = Depends(get_current_principal),
    session: AsyncSession = Depends(get_session),
) -> list[SavedPlaceResponse]:
    user = await get_or_create_db_user(session, principal)
    rows = (
        (
            await session.execute(
                select(SavedPlace)
                .where(SavedPlace.user_id == user.id)
                .order_by(SavedPlace.created_at.desc())
            )
        )
        .scalars()
        .all()
    )
    await session.commit()
    return [
        SavedPlaceResponse(
            id=r.id,
            place_id=r.place_id,
            label=r.label,
            category=r.category,
            note=r.note,
            created_at=r.created_at,
        )
        for r in rows
    ]


@router.post("/saved-places", response_model=SavedPlaceResponse, status_code=201)
async def save_place(
    body: SavedPlaceCreateRequest,
    principal: AuthPrincipal = Depends(get_current_principal),
    session: AsyncSession = Depends(get_session),
) -> SavedPlaceResponse:
    user = await get_or_create_db_user(session, principal)
    cat, _ = normalize_category_and_sub(body.category)
    existing = (
        await session.execute(
            select(SavedPlace).where(
                SavedPlace.user_id == user.id,
                SavedPlace.place_id == body.place_id,
            )
        )
    ).scalar_one_or_none()
    if existing is None:
        existing = SavedPlace(
            user_id=user.id,
            place_id=body.place_id,
            label=body.label,
            category=cat,
            note=body.note,
        )
        session.add(existing)
        if cat != "unmapped":
            session.add(
                UserActivity(
                    user_id=user.id,
                    source="routewise_saved_place",
                    activity_type="saved",
                    category=cat,
                    dedupe_key=f"saved:{body.place_id}",
                )
            )
    else:
        existing.label = body.label
        existing.note = body.note

    await session.commit()
    return SavedPlaceResponse(
        id=existing.id,
        place_id=existing.place_id,
        label=existing.label,
        category=existing.category,
        note=existing.note,
        created_at=existing.created_at,
    )


@router.delete("/saved-places/{place_id}")
async def delete_saved_place(
    place_id: str,
    principal: AuthPrincipal = Depends(get_current_principal),
    session: AsyncSession = Depends(get_session),
) -> dict[str, str]:
    user = await get_or_create_db_user(session, principal)
    row = (
        await session.execute(
            select(SavedPlace).where(
                SavedPlace.user_id == user.id,
                SavedPlace.place_id == place_id,
            )
        )
    ).scalar_one_or_none()
    if row is None:
        raise NotFoundError("Saved place not found.")
    await session.delete(row)
    await session.commit()
    return {"status": "deleted", "place_id": place_id}


def _prefs_to_response(prefs: UserPreferences) -> PreferencesResponse:
    return PreferencesResponse(
        preferred_categories=list(prefs.preferred_categories or []),
        excluded_categories=list(prefs.excluded_categories or []),
        preferred_cuisines=list(prefs.preferred_cuisines or []),
        dietary_restrictions=list(prefs.dietary_restrictions or []),
        strict_dietary=bool(prefs.strict_dietary),
        max_price_level=prefs.max_price_level,
        preferred_radius_meters=int(prefs.preferred_radius_meters),
        max_detour_minutes=int(prefs.max_detour_minutes),
        max_detour_meters=int(prefs.max_detour_meters),
        personalisation_enabled=bool(prefs.personalisation_enabled),
        proactive_voice_enabled=bool(prefs.proactive_voice_enabled),
        onboarding_completed=bool(prefs.onboarding_completed),
    )
