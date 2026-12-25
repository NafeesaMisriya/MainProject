"""ORM models for Journeys and ordered JourneyStops enforcing the Destination Invariant."""

from __future__ import annotations

import uuid
from datetime import UTC, datetime

from sqlalchemy import DateTime, Float, ForeignKey, Integer, String, Text
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.core.database import Base


class Journey(Base):
    """Active or completed user journey with immutable original_destination (Invariant I-3)."""

    __tablename__ = "journeys"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=lambda: str(uuid.uuid4()))
    user_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True
    )
    status: Mapped[str] = mapped_column(String(32), nullable=False, default="active", index=True)

    origin_lat: Mapped[float] = mapped_column(Float, nullable=False)
    origin_lng: Mapped[float] = mapped_column(Float, nullable=False)

    # Immutable unless user explicitly invokes replace_destination
    original_destination_place_id: Mapped[str | None] = mapped_column(String(160), nullable=True)
    original_destination_name: Mapped[str] = mapped_column(String(200), nullable=False)
    original_destination_lat: Mapped[float] = mapped_column(Float, nullable=False)
    original_destination_lng: Mapped[float] = mapped_column(Float, nullable=False)

    # Current active target (next pending stop, or original_destination when no pending stops)
    active_target_type: Mapped[str] = mapped_column(
        String(32), nullable=False, default="destination"
    )
    active_target_stop_id: Mapped[str | None] = mapped_column(String(36), nullable=True)
    active_target_name: Mapped[str] = mapped_column(String(200), nullable=False)
    active_target_lat: Mapped[float] = mapped_column(Float, nullable=False)
    active_target_lng: Mapped[float] = mapped_column(Float, nullable=False)

    # Last valid active route metadata (preserved intact if a subsequent reroute fails)
    last_valid_polyline: Mapped[str | None] = mapped_column(Text, nullable=True)
    last_valid_distance_meters: Mapped[int | None] = mapped_column(Integer, nullable=True)
    last_valid_duration_seconds: Mapped[int | None] = mapped_column(Integer, nullable=True)

    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, default=lambda: datetime.now(UTC)
    )
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        nullable=False,
        default=lambda: datetime.now(UTC),
        onupdate=lambda: datetime.now(UTC),
    )

    stops: Mapped[list[JourneyStop]] = relationship(
        back_populates="journey",
        cascade="all, delete-orphan",
        order_by="JourneyStop.position",
        lazy="selectin",
    )


class JourneyStop(Base):
    """Ordered intermediate stopover belonging to a Journey."""

    __tablename__ = "journey_stops"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=lambda: str(uuid.uuid4()))
    journey_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("journeys.id", ondelete="CASCADE"), nullable=False, index=True
    )
    place_id: Mapped[str] = mapped_column(String(160), nullable=False)
    name: Mapped[str] = mapped_column(String(200), nullable=False)
    category: Mapped[str] = mapped_column(String(64), nullable=False, default="unmapped")
    latitude: Mapped[float] = mapped_column(Float, nullable=False)
    longitude: Mapped[float] = mapped_column(Float, nullable=False)
    position: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    status: Mapped[str] = mapped_column(String(32), nullable=False, default="pending")
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, default=lambda: datetime.now(UTC)
    )

    journey: Mapped[Journey] = relationship(back_populates="stops")
