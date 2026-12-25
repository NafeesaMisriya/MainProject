"""Unified Explore & Destination personalized recommendation and feedback endpoints."""

from __future__ import annotations

from datetime import UTC, datetime, timedelta
from typing import Literal

from fastapi import APIRouter, Depends
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.dependencies.auth import get_current_principal
from app.api.dependencies.providers import get_discovery_service, get_session
from app.core.auth import AuthPrincipal
from app.models.preferences import PlaceSuppression, RecommendationFeedback, UserActivity
from app.services.discovery.discovery_service import DiscoveryResult, DiscoveryService
from app.services.recommendations.models import MovementState, TravelMode
from app.services.recommendations.taxonomy import normalize_category_and_sub
from app.services.user_service import get_or_create_db_user

router = APIRouter(prefix="/recommendations", tags=["recommendations"])


class PersonalizedRecommendationRequest(BaseModel):
    latitude: float = Field(ge=-90.0, le=90.0)
    longitude: float = Field(ge=-180.0, le=180.0)
    mode: TravelMode = TravelMode.EXPLORE
    movement_state: MovementState = MovementState.STATIONARY
    focus_category: str | None = Field(default=None, max_length=64)
    dietary_filter: str | None = Field(default=None, max_length=64)
    encoded_polyline: str | None = None
    destination_lat: float | None = Field(default=None, ge=-90.0, le=90.0)
    destination_lng: float | None = Field(default=None, ge=-180.0, le=180.0)
    base_route_distance_meters: int | None = Field(default=None, ge=0)
    base_route_duration_seconds: int | None = Field(default=None, ge=0)
    local_hour: int | None = Field(default=None, ge=0, le=23)
    heading_deg: float | None = Field(default=None, ge=0.0, le=360.0)
    speed_mps: float | None = Field(default=None, ge=0.0)
    currently_selected_place_id: str | None = None
    recent_announced_categories: list[str] = Field(default_factory=list, max_length=10)
    max_results: int = Field(default=12, ge=1, le=20)


class RecommendationFeedbackRequest(BaseModel):
    place_id: str = Field(min_length=2, max_length=160)
    category: str = Field(default="unmapped", max_length=64)
    subcategory: str | None = Field(default=None, max_length=64)
    feedback_type: Literal[
        "like",
        "dislike",
        "not_interested",
        "saved",
        "skipped",
        "opened",
        "visited",
    ]


@router.post("/personalized", response_model=DiscoveryResult)
async def get_personalized_recommendations(
    body: PersonalizedRecommendationRequest,
    principal: AuthPrincipal = Depends(get_current_principal),
    discovery: DiscoveryService = Depends(get_discovery_service),
    session: AsyncSession = Depends(get_session),
) -> DiscoveryResult:
    user = await get_or_create_db_user(session, principal)
    result = await discovery.recommend(
        session=session,
        user_id=user.id,
        user_key=principal.user_key,
        latitude=body.latitude,
        longitude=body.longitude,
        mode=body.mode,
        movement_state=body.movement_state,
        focus_category=body.focus_category,
        dietary_filter=body.dietary_filter,
        encoded_polyline=body.encoded_polyline,
        destination_lat=body.destination_lat,
        destination_lng=body.destination_lng,
        base_route_distance_meters=body.base_route_distance_meters,
        base_route_duration_seconds=body.base_route_duration_seconds,
        local_hour=body.local_hour,
        heading_deg=body.heading_deg,
        speed_mps=body.speed_mps,
        currently_selected_place_id=body.currently_selected_place_id,
        recent_announced_categories=body.recent_announced_categories,
        max_results=body.max_results,
    )
    await session.commit()
    return result


@router.post("/feedback", status_code=201)
async def record_feedback(
    body: RecommendationFeedbackRequest,
    principal: AuthPrincipal = Depends(get_current_principal),
    session: AsyncSession = Depends(get_session),
) -> dict[str, object]:
    user = await get_or_create_db_user(session, principal)
    cat, sub = normalize_category_and_sub(body.category, body.subcategory)
    now = datetime.now(UTC)

    session.add(
        RecommendationFeedback(
            user_id=user.id,
            place_id=body.place_id,
            category=cat,
            subcategory=sub,
            feedback_type=body.feedback_type,
            created_at=now,
        )
    )

    suppressed = False
    if body.feedback_type in {"dislike", "not_interested"}:
        expires_at = now + timedelta(days=30)
        existing = (
            await session.execute(
                select(PlaceSuppression).where(
                    PlaceSuppression.user_id == user.id,
                    PlaceSuppression.place_id == body.place_id,
                )
            )
        ).scalar_one_or_none()
        if existing is None:
            session.add(
                PlaceSuppression(
                    user_id=user.id,
                    place_id=body.place_id,
                    reason=body.feedback_type,
                    expires_at=expires_at,
                )
            )
        else:
            existing.reason = body.feedback_type
            existing.expires_at = expires_at
        suppressed = True
    elif body.feedback_type in {"like", "saved", "visited", "opened"} and cat != "unmapped":
        session.add(
            UserActivity(
                user_id=user.id,
                source="routewise_feedback",
                activity_type=body.feedback_type,
                category=cat,
                subcategory=sub,
                dedupe_key=f"{body.feedback_type}:{body.place_id}:{now.date().isoformat()}",
                occurred_at=now,
            )
        )

    await session.commit()
    return {
        "status": "recorded",
        "place_id": body.place_id,
        "feedback_type": body.feedback_type,
        "suppressed": suppressed,
    }
