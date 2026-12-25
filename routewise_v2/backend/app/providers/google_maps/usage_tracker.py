"""Persistent Google Maps Platform usage accounting and server-side budget guard."""

from __future__ import annotations

from dataclasses import dataclass
from datetime import UTC, datetime

from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import Settings
from app.core.errors import QuotaExceededError


@dataclass(slots=True)
class UsageRecord:
    service: str
    operation: str
    sku_tier: str
    field_mask_profile: str
    request_count: int
    matrix_elements: int
    user_key: str
    status: str
    error_code: str | None
    created_at: datetime


class ProviderUsageGuard:
    """Tracks Google Maps Platform usage and enforces conservative daily caps.

    Uses the persistent `provider_usage_ledger` PostgreSQL/SQLite table whenever
    an `AsyncSession` is provided so Render restarts never reset spend caps, and
    keeps an in-memory fallback for standalone unit tests without a DB session.
    """

    def __init__(
        self,
        settings: Settings,
        session: AsyncSession | None = None,
    ) -> None:
        self._settings = settings
        self._session = session
        self._memory_records: list[UsageRecord] = []

    def _daily_budget_for(self, service: str, *, matrix_elements: int = 0) -> int:
        if matrix_elements > 0 or service == "google_routes_matrix":
            return self._settings.google_matrix_element_daily_budget
        if service == "google_routes":
            return self._settings.google_routes_daily_budget
        return self._settings.google_places_daily_budget

    async def get_today_usage(
        self,
        service: str,
        *,
        count_matrix_elements: bool = False,
    ) -> int:
        now = datetime.now(UTC)
        day_start = datetime(now.year, now.month, now.day, tzinfo=UTC)

        if self._session is not None:
            from app.models.usage_ledger import ProviderUsageLedger

            metric_col = (
                ProviderUsageLedger.matrix_elements
                if count_matrix_elements
                else ProviderUsageLedger.request_count
            )
            stmt = select(func.coalesce(func.sum(metric_col), 0)).where(
                ProviderUsageLedger.service == service,
                ProviderUsageLedger.status == "ok",
                ProviderUsageLedger.created_at >= day_start,
            )
            result = await self._session.execute(stmt)
            return int(result.scalar_one() or 0)

        total = 0
        for rec in self._memory_records:
            if rec.service == service and rec.status == "ok" and rec.created_at >= day_start:
                total += rec.matrix_elements if count_matrix_elements else rec.request_count
        return total

    async def assert_within_budget(
        self,
        *,
        service: str,
        operation: str,
        sku_tier: str,
        field_mask_profile: str,
        user_key: str,
        request_count: int = 1,
        matrix_elements: int = 0,
    ) -> None:
        if not self._settings.google_usage_guard_enabled:
            return

        count_elements = matrix_elements > 0 or service == "google_routes_matrix"
        budget = self._daily_budget_for(service, matrix_elements=matrix_elements)
        effective_cap = int(budget * self._settings.google_usage_safety_margin)
        if budget > 0 and effective_cap == 0:
            effective_cap = budget
        used = await self.get_today_usage(service, count_matrix_elements=count_elements)
        increment = matrix_elements if count_elements else request_count

        if used + increment > effective_cap:
            await self.record(
                service=service,
                operation=operation,
                sku_tier=sku_tier,
                field_mask_profile=field_mask_profile,
                user_key=user_key,
                request_count=0,
                matrix_elements=0,
                status="budget_rejected",
                error_code="daily_budget_reached",
            )
            raise QuotaExceededError(
                f"Daily {service} budget reached ({used}/{effective_cap}).",
                details={
                    "service": service,
                    "operation": operation,
                    "used": used,
                    "cap": effective_cap,
                },
            )

    async def record(
        self,
        *,
        service: str,
        operation: str,
        sku_tier: str,
        field_mask_profile: str,
        user_key: str,
        request_count: int = 1,
        matrix_elements: int = 0,
        status: str = "ok",
        error_code: str | None = None,
    ) -> None:
        now = datetime.now(UTC)
        if self._session is not None:
            from app.models.usage_ledger import ProviderUsageLedger

            row = ProviderUsageLedger(
                service=service,
                operation=operation,
                sku_tier=sku_tier,
                field_mask_profile=field_mask_profile,
                request_count=request_count,
                matrix_elements=matrix_elements,
                user_key=user_key,
                status=status,
                error_code=error_code,
                created_at=now,
            )
            self._session.add(row)
            await self._session.flush()
            return

        self._memory_records.append(
            UsageRecord(
                service=service,
                operation=operation,
                sku_tier=sku_tier,
                field_mask_profile=field_mask_profile,
                request_count=request_count,
                matrix_elements=matrix_elements,
                user_key=user_key,
                status=status,
                error_code=error_code,
                created_at=now,
            )
        )
