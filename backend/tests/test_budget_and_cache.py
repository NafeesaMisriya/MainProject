"""Tests for TTLCache, per-user quotas, dev quota override, and provider caps."""

import time

from app.core.budget import RequestBudgetGuard, resolve_debug_quota_override
from app.core.cache import TTLCache
from app.core.config import Settings


def test_ttl_cache_hit_miss_eviction_and_expiry(monkeypatch) -> None:
    now = 100.0
    monkeypatch.setattr(time, "monotonic", lambda: now)

    cache = TTLCache(ttl_seconds=60, max_entries=2)
    assert cache.get("missing") is None

    cache.set("a", [1])
    cache.set("b", [2])
    assert cache.get("a") == [1]

    # Adding 'c' should evict least-recently-used 'b'
    cache.set("c", [3])
    assert cache.get("b") is None
    assert cache.get("c") == [3]

    # Advance past TTL
    now += 61.0
    assert cache.get("a") is None
    stats = cache.stats()
    assert stats["hits"] >= 2
    assert stats["misses"] >= 3


def test_user_quota_and_dev_override_behavior() -> None:
    dev_settings = Settings(
        app_env="development",
        guest_daily_explore_limit=2,
        allow_debug_quota_override=True,
    )
    guard = RequestBudgetGuard(dev_settings)

    d1 = guard.check_and_consume_user_quota("guest-1", "guest", "explore")
    d2 = guard.check_and_consume_user_quota("guest-1", "guest", "explore")
    d3_blocked = guard.check_and_consume_user_quota("guest-1", "guest", "explore")
    assert d1.allowed is True
    assert d2.allowed is True
    assert d3_blocked.allowed is False
    assert d3_blocked.reason == "user_quota"

    # With dev override in development, request succeeds and records override_applied=True
    d4_override = guard.check_and_consume_user_quota(
        "guest-1", "guest", "explore", debug_override=True
    )
    assert d4_override.allowed is True
    assert d4_override.override_applied is True

    # Outside development, debug_override=True MUST be ignored
    prod_settings = Settings(
        app_env="production",
        database_url="postgresql://u:p@ep-test.neon.tech/neondb?sslmode=require",
        guest_daily_explore_limit=1,
        allow_debug_quota_override=True,
    )
    prod_guard = RequestBudgetGuard(prod_settings)
    assert prod_guard.check_and_consume_user_quota("g1", "guest", "explore").allowed
    blocked = prod_guard.check_and_consume_user_quota(
        "g1", "guest", "explore", debug_override=True
    )
    assert blocked.allowed is False
    assert blocked.override_applied is False
    assert blocked.reason == "user_quota"


def test_provider_daily_and_per_minute_caps() -> None:
    settings = Settings(geoapify_daily_limit=2, ors_daily_limit=10, ors_per_minute_limit=2)
    guard = RequestBudgetGuard(settings)

    assert guard.check_and_consume_provider_quota("geoapify").allowed is True
    assert guard.check_and_consume_provider_quota("geoapify").allowed is True
    geo_blocked = guard.check_and_consume_provider_quota("geoapify")
    assert geo_blocked.allowed is False
    assert geo_blocked.reason == "provider_budget"

    assert guard.check_and_consume_provider_quota("ors").allowed is True
    assert guard.check_and_consume_provider_quota("ors").allowed is True
    ors_rpm_blocked = guard.check_and_consume_provider_quota("ors")
    assert ors_rpm_blocked.allowed is False
    assert ors_rpm_blocked.reason == "provider_rate_limit"


def test_resolve_debug_quota_override_strictly_gated_to_dev_and_debug() -> None:
    dev_debug = Settings(app_env="development", debug=True, allow_debug_quota_override=True)
    assert resolve_debug_quota_override("true", dev_debug) is True
    assert resolve_debug_quota_override("1", dev_debug) is True
    assert resolve_debug_quota_override("false", dev_debug) is False
    assert resolve_debug_quota_override(None, dev_debug) is False

    dev_no_debug = Settings(app_env="development", debug=False, allow_debug_quota_override=True)
    assert resolve_debug_quota_override("true", dev_no_debug) is False

    prod_with_debug = Settings(
        app_env="production",
        database_url="postgresql://u:p@ep-test.neon.tech/neondb?sslmode=require",
        debug=True,
        allow_debug_quota_override=True,
    )
    assert resolve_debug_quota_override("true", prod_with_debug) is False

