"""Persistent Google Maps Platform usage accounting table."""

from __future__ import annotations

import uuid
from datetime import UTC, datetime

from sqlalchemy import DateTime, Integer, String
from sqlalchemy.orm import Mapped, mapped_column

from app.core.database import Base


class ProviderUsageLedger(Base):
    """Stores per-operation Google Maps Platform request & matrix-element usage."""

    __tablename__ = "provider_usage_ledger"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=lambda: str(uuid.uuid4()))
    service: Mapped[str] = mapped_column(String(48), nullable=False, index=True)
    operation: Mapped[str] = mapped_column(String(64), nullable=False)
    sku_tier: Mapped[str] = mapped_column(String(32), nullable=False)
    field_mask_profile: Mapped[str] = mapped_column(String(64), nullable=False)
    request_count: Mapped[int] = mapped_column(Integer, nullable=False, default=1)
    matrix_elements: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    user_key: Mapped[str] = mapped_column(String(140), nullable=False, index=True)
    status: Mapped[str] = mapped_column(String(32), nullable=False, default="ok", index=True)
    error_code: Mapped[str | None] = mapped_column(String(64), nullable=True)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        nullable=False,
        default=lambda: datetime.now(UTC),
        index=True,
    )
