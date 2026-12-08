"""Journey and intermediate stop ORM models preserving Destination Invariant."""

import uuid
from datetime import UTC, datetime

from sqlalchemy import DateTime, Float, ForeignKey, Integer, String, Text
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.core.database import Base


def _utcnow() -> datetime:
    return datetime.now(UTC)


def _uuid() -> str:
    return str(uuid.uuid4())


class Journey(Base):
    __tablename__ = "journeys"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=_uuid)
    user_id: Mapped[str | None] = mapped_column(
        String(36), ForeignKey("users.id", ondelete="CASCADE"), nullable=True, index=True
    )
    mode: Mapped[str] = mapped_column(String(32), default="destination", nullable=False)
    original_destination_place_id: Mapped[str] = mapped_column(
        String(256), nullable=False
    )
    original_destination_name: Mapped[str] = mapped_column(String(256), nullable=False)
    original_destination_lat: Mapped[float] = mapped_column(Float, nullable=False)
    original_destination_lng: Mapped[float] = mapped_column(Float, nullable=False)
    active_target_place_id: Mapped[str | None] = mapped_column(
        String(256), nullable=True
    )
    active_target_name: Mapped[str | None] = mapped_column(String(256), nullable=True)
    route_polyline: Mapped[str | None] = mapped_column(Text, nullable=True)
    status: Mapped[str] = mapped_column(String(32), default="active", nullable=False)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), default=_utcnow, nullable=False
    )
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), default=_utcnow, onupdate=_utcnow, nullable=False
    )

    stops: Mapped[list["JourneyStop"]] = relationship(
        back_populates="journey",
        cascade="all, delete-orphan",
        order_by="JourneyStop.sequence",
    )


class JourneyStop(Base):
    __tablename__ = "journey_stops"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=_uuid)
    journey_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("journeys.id", ondelete="CASCADE"), nullable=False, index=True
    )
    place_id: Mapped[str] = mapped_column(String(256), nullable=False)
    name: Mapped[str] = mapped_column(String(256), nullable=False)
    latitude: Mapped[float] = mapped_column(Float, nullable=False)
    longitude: Mapped[float] = mapped_column(Float, nullable=False)
    sequence: Mapped[int] = mapped_column(Integer, nullable=False)
    status: Mapped[str] = mapped_column(String(32), default="pending", nullable=False)
    added_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), default=_utcnow, nullable=False
    )
    completed_at: Mapped[datetime | None] = mapped_column(
        DateTime(timezone=True), nullable=True
    )

    journey: Mapped[Journey] = relationship(back_populates="stops")

