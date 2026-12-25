"""ORM models for user preferences, interests, activities, saved places, and feedback."""

from __future__ import annotations

import uuid
from datetime import UTC, datetime

from sqlalchemy import (
    JSON,
    Boolean,
    DateTime,
    Float,
    ForeignKey,
    Integer,
    String,
    UniqueConstraint,
)
from sqlalchemy.orm import Mapped, mapped_column

from app.core.database import Base


class UserPreferences(Base):
    """Per-user explicit travel preferences, onboarding state, and personalisation toggle."""

    __tablename__ = "user_preferences"

    user_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("users.id", ondelete="CASCADE"), primary_key=True
    )
    preferred_categories: Mapped[list[str]] = mapped_column(JSON, nullable=False, default=list)
    excluded_categories: Mapped[list[str]] = mapped_column(JSON, nullable=False, default=list)
    preferred_cuisines: Mapped[list[str]] = mapped_column(JSON, nullable=False, default=list)
    dietary_restrictions: Mapped[list[str]] = mapped_column(JSON, nullable=False, default=list)
    strict_dietary: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    max_price_level: Mapped[int | None] = mapped_column(Integer, nullable=True)
    preferred_radius_meters: Mapped[int] = mapped_column(Integer, nullable=False, default=5000)
    max_detour_minutes: Mapped[int] = mapped_column(Integer, nullable=False, default=15)
    max_detour_meters: Mapped[int] = mapped_column(Integer, nullable=False, default=5000)
    personalisation_enabled: Mapped[bool] = mapped_column(Boolean, nullable=False, default=True)
    proactive_voice_enabled: Mapped[bool] = mapped_column(Boolean, nullable=False, default=True)
    onboarding_completed: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        nullable=False,
        default=lambda: datetime.now(UTC),
        onupdate=lambda: datetime.now(UTC),
    )


class UserInterest(Base):
    """Explicit or derived user interest node in the controlled 2-level taxonomy."""

    __tablename__ = "user_interests"
    __table_args__ = (
        UniqueConstraint("user_id", "category", "subcategory", name="uq_user_interest_node"),
    )

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=lambda: str(uuid.uuid4()))
    user_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True
    )
    category: Mapped[str] = mapped_column(String(64), nullable=False)
    subcategory: Mapped[str] = mapped_column(String(64), nullable=False, default="")
    score: Mapped[float] = mapped_column(Float, nullable=False, default=0.8)
    confidence: Mapped[float] = mapped_column(Float, nullable=False, default=0.9)
    sources: Mapped[list[str]] = mapped_column(JSON, nullable=False, default=list)
    user_confirmed: Mapped[bool] = mapped_column(Boolean, nullable=False, default=True)
    active: Mapped[bool] = mapped_column(Boolean, nullable=False, default=True)
    last_observed_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, default=lambda: datetime.now(UTC)
    )
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, default=lambda: datetime.now(UTC)
    )
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        nullable=False,
        default=lambda: datetime.now(UTC),
        onupdate=lambda: datetime.now(UTC),
    )


class UserActivity(Base):
    """Minimal in-app learning event (180-day retention, user-deletable)."""

    __tablename__ = "user_activities"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=lambda: str(uuid.uuid4()))
    user_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True
    )
    source: Mapped[str] = mapped_column(String(48), nullable=False)
    activity_type: Mapped[str] = mapped_column(String(32), nullable=False)
    category: Mapped[str] = mapped_column(String(64), nullable=False)
    subcategory: Mapped[str | None] = mapped_column(String(64), nullable=True)
    dedupe_key: Mapped[str | None] = mapped_column(String(160), nullable=True, index=True)
    occurred_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, default=lambda: datetime.now(UTC), index=True
    )


class SavedPlace(Base):
    """User-owned bookmark referencing Google place_id (ToS-compliant)."""

    __tablename__ = "saved_places"
    __table_args__ = (UniqueConstraint("user_id", "place_id", name="uq_saved_places_user_place"),)

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=lambda: str(uuid.uuid4()))
    user_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True
    )
    place_id: Mapped[str] = mapped_column(String(160), nullable=False)
    label: Mapped[str] = mapped_column(String(200), nullable=False)
    category: Mapped[str] = mapped_column(String(64), nullable=False, default="unmapped")
    note: Mapped[str | None] = mapped_column(String(300), nullable=True)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, default=lambda: datetime.now(UTC)
    )


class RecommendationFeedback(Base):
    """Explicit recommendation feedback (like, dislike, saved, skipped, opened, visited)."""

    __tablename__ = "recommendation_feedback"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=lambda: str(uuid.uuid4()))
    user_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True
    )
    place_id: Mapped[str] = mapped_column(String(160), nullable=False, index=True)
    category: Mapped[str] = mapped_column(String(64), nullable=False, default="unmapped")
    subcategory: Mapped[str | None] = mapped_column(String(64), nullable=True)
    feedback_type: Mapped[str] = mapped_column(String(32), nullable=False)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, default=lambda: datetime.now(UTC), index=True
    )


class PlaceSuppression(Base):
    """Temporary hard suppression after dislike / not_interested (Stage 3)."""

    __tablename__ = "place_suppressions"
    __table_args__ = (
        UniqueConstraint("user_id", "place_id", name="uq_place_suppressions_user_place"),
    )

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=lambda: str(uuid.uuid4()))
    user_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True
    )
    place_id: Mapped[str] = mapped_column(String(160), nullable=False)
    reason: Mapped[str] = mapped_column(String(32), nullable=False, default="not_interested")
    expires_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, index=True
    )
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, default=lambda: datetime.now(UTC)
    )
