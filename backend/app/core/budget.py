"""Per-provider and per-user request budget guard with dev quota override."""

import time
from collections import deque
from datetime import UTC, datetime

from pydantic import BaseModel

from app.core.config import Settings

DEBUG_QUOTA_OVERRIDE_HEADER = "X-RouteWise-Debug-Quota-Override"


def resolve_debug_quota_override(header_value: str | None, settings: Settings) -> bool:
    """Resolve client debug override header; always False outside dev+debug mode."""
    if not settings.debug_quota_override_allowed or header_value is None:
        return False
    return header_value.strip().lower() in {"true", "1", "yes"}


class QuotaDecision(BaseModel):
    """Result of evaluating a user or provider request budget check."""

    allowed: bool
    reason: str | None = None
    override_applied: bool = False
    remaining: int | None = None
    retry_after_seconds: int | None = None


class RequestBudgetGuard:
    """Tracks per-provider and per-user request quotas in memory for zero-cost protection."""

    def __init__(self, settings: Settings) -> None:
        self._settings = settings
        self._current_utc_date = self._utc_date_str()
        self._provider_daily: dict[str, int] = {}
        self._provider_minute_timestamps: dict[str, deque[float]] = {}
        self._user_daily: dict[tuple[str, str, str], int] = {}

    @staticmethod
    def _utc_date_str() -> str:
        return datetime.now(UTC).strftime("%Y-%m-%d")

    def _roll_day_if_needed(self) -> None:
        today = self._utc_date_str()
        if today != self._current_utc_date:
            self._current_utc_date = today
            self._provider_daily.clear()
            self._user_daily.clear()

    def _provider_limits(self, provider: str) -> tuple[int | None, int | None]:
        name = provider.lower()
        if name == "geoapify":
            return self._settings.geoapify_daily_limit, None
        if name == "ors":
            return self._settings.ors_daily_limit, self._settings.ors_per_minute_limit
        if name == "gemini":
            return (
                self._settings.gemini_daily_limit,
                self._settings.gemini_per_minute_limit,
            )
        return None, None

    def _user_limit(self, tier: str, endpoint_group: str) -> int:
        is_signed_in = tier.lower() in {"user", "signed_in"}
        group = endpoint_group.lower()
        if group == "explore":
            return (
                self._settings.user_daily_explore_limit
                if is_signed_in
                else self._settings.guest_daily_explore_limit
            )
        if group == "route":
            return (
                self._settings.user_daily_route_limit
                if is_signed_in
                else self._settings.guest_daily_route_limit
            )
        if group == "search":
            return (
                self._settings.user_daily_search_limit
                if is_signed_in
                else self._settings.guest_daily_search_limit
            )
        if group == "voice":
            return (
                self._settings.user_daily_voice_limit
                if is_signed_in
                else self._settings.guest_daily_voice_limit
            )
        return self._settings.guest_daily_explore_limit

    def check_and_consume_user_quota(
        self,
        user_key: str,
        tier: str,
        endpoint_group: str,
        debug_override: bool = False,
    ) -> QuotaDecision:
        """Check and consume a per-user daily request slot, honoring dev-only override."""
        self._roll_day_if_needed()
        limit = self._user_limit(tier, endpoint_group)
        counter_key = (user_key, self._current_utc_date, endpoint_group.lower())
        used = self._user_daily.get(counter_key, 0)

        override_active = bool(
            debug_override and self._settings.debug_quota_override_allowed
        )

        if used >= limit and not override_active:
            return QuotaDecision(
                allowed=False,
                reason="user_quota",
                override_applied=False,
                remaining=0,
                retry_after_seconds=3600,
            )

        new_used = used + 1
        self._user_daily[counter_key] = new_used
        remaining = max(0, limit - new_used) if not override_active else None
        return QuotaDecision(
            allowed=True,
            reason=None,
            override_applied=override_active and used >= limit,
            remaining=remaining,
            retry_after_seconds=None,
        )

    def check_and_consume_provider_quota(
        self, provider: str, cost: int = 1
    ) -> QuotaDecision:
        """Check and consume a provider safety cap before issuing an upstream call."""
        if cost <= 0:
            raise ValueError("cost must be positive")
        self._roll_day_if_needed()
        key = provider.lower()
        daily_limit, per_minute_limit = self._provider_limits(key)
        used_today = self._provider_daily.get(key, 0)

        if daily_limit is not None and used_today + cost > daily_limit:
            return QuotaDecision(
                allowed=False,
                reason="provider_budget",
                remaining=max(0, daily_limit - used_today),
                retry_after_seconds=3600,
            )

        now = time.monotonic()
        if per_minute_limit is not None:
            window = self._provider_minute_timestamps.setdefault(key, deque())
            while window and now - window[0] >= 60.0:
                window.popleft()
            if len(window) + cost > per_minute_limit:
                retry_after = max(1, int(60.0 - (now - window[0])))
                return QuotaDecision(
                    allowed=False,
                    reason="provider_rate_limit",
                    remaining=0,
                    retry_after_seconds=retry_after,
                )
            for _ in range(cost):
                window.append(now)

        self._provider_daily[key] = used_today + cost
        remaining = (
            max(0, daily_limit - self._provider_daily[key])
            if daily_limit is not None
            else None
        )
        return QuotaDecision(allowed=True, remaining=remaining)

    def snapshot(self) -> dict[str, object]:
        """Return non-PII counter snapshot for health and debug observability."""
        self._roll_day_if_needed()
        return {
            "utc_date": self._current_utc_date,
            "provider_daily_counts": dict(self._provider_daily),
            "active_user_buckets": len(self._user_daily),
            "debug_quota_override_allowed": self._settings.debug_quota_override_allowed,
        }

