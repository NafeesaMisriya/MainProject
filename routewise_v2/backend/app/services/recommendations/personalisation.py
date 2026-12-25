"""Authoritative Noisy-OR recency-decayed interest scorer & negative-penalty engine."""

from __future__ import annotations

import math
from collections import defaultdict
from collections.abc import Sequence
from dataclasses import dataclass
from datetime import UTC, datetime

from app.services.recommendations.models import (
    InterestNodeScore,
    ProfileStatus,
    UserInterestProfileInput,
)
from app.services.recommendations.taxonomy import (
    is_sensitive_trait,
    normalize_category_and_sub,
)

# Starting signal weights (w_max = 5.0) per ROUTEWISE_ALGORITHMS_AND_EQUATIONS.md B.13
SIGNAL_WEIGHTS: dict[str, float] = {
    "explicit_interest": 5.0,
    "saved": 4.0,
    "repeated_search": 3.0,
    "like": 3.0,
    "accept": 3.0,
    "visited": 3.0,
    "opened": 1.0,
    "view": 1.0,
    "dislike": 4.0,
    "not_interested": 4.0,
}

SOURCE_RELIABILITY: dict[str, float] = {
    "manual_interest": 0.90,
    "routewise_saved_place": 0.70,
    "routewise_feedback": 0.60,
    "routewise_search": 0.50,
    "user_export": 0.40,
    "confirmed_share": 0.35,
    "routewise_view": 0.30,
}

W_MAX = 5.0
MAX_EVENTS_PER_WINDOW = 3
WINDOW_DAYS = 30.0
SKIP_WINDOW_DAYS = 14.0
SKIP_THRESHOLD_COUNT = 5
MAX_SKIP_NEGATIVE_PENALTY = 0.20


@dataclass(frozen=True, slots=True)
class InterestEventInput:
    event_type: str
    source: str
    category: str
    subcategory: str | None
    occurred_at: datetime
    dedupe_key: str | None = None
    is_manual_explicit: bool = False


def build_interest_profile(
    *,
    events: Sequence[InterestEventInput],
    personalisation_enabled: bool,
    now: datetime | None = None,
    half_life_days: float = 60.0,
) -> UserInterestProfileInput:
    """Compute authoritative Noisy-OR interest scores, node/profile confidence, and negative π."""
    if not personalisation_enabled:
        return UserInterestProfileInput(status=ProfileStatus.DISABLED)

    ref_now = now or datetime.now(UTC)
    decay_lambda = math.log(2.0) / max(1.0, half_life_days)

    # Deduplicate events by dedupe_key or (type, cat, sub, day)
    seen_keys: set[str] = set()
    positive_by_node: dict[tuple[str, str | None], list[InterestEventInput]] = defaultdict(list)
    negative_by_cat: dict[str, list[InterestEventInput]] = defaultdict(list)
    skips_by_cat: dict[str, int] = defaultdict(int)
    engaged_cats_14d: set[str] = set()

    for ev in events:
        if is_sensitive_trait(ev.category) or (
            ev.subcategory and is_sensitive_trait(ev.subcategory)
        ):
            continue
        cat, sub = normalize_category_and_sub(ev.category, ev.subcategory)
        if cat == "unmapped":
            continue

        day_str = ev.occurred_at.date().isoformat()
        dkey = ev.dedupe_key or f"{ev.event_type}:{cat}:{sub or ''}:{day_str}"
        if dkey in seen_keys:
            continue
        seen_keys.add(dkey)

        age_days = max(0.0, (ref_now - ev.occurred_at).total_seconds() / 86_400.0)
        ev_type = ev.event_type.strip().lower()

        if ev_type == "skipped":
            if age_days <= SKIP_WINDOW_DAYS:
                skips_by_cat[cat] += 1
            continue

        if ev_type in {"dislike", "not_interested"}:
            negative_by_cat[cat].append(ev)
            continue

        if ev_type in SIGNAL_WEIGHTS:
            if age_days <= SKIP_WINDOW_DAYS:
                engaged_cats_14d.add(cat)
            positive_by_node[(cat, sub)].append(ev)

    nodes: list[InterestNodeScore] = []
    for (cat, sub), node_events in sorted(positive_by_node.items()):
        # Enforce contribution cap n_cap = 3 per event_type per 30-day window
        counts_per_type_window: dict[str, int] = defaultdict(int)
        prod_score = 1.0
        distinct_sources: set[str] = set()

        for ev in sorted(node_events, key=lambda e: e.occurred_at, reverse=True):
            age_days = max(0.0, (ref_now - ev.occurred_at).total_seconds() / 86_400.0)
            ev_type = ev.event_type.strip().lower()
            if not ev.is_manual_explicit and age_days <= WINDOW_DAYS:
                if counts_per_type_window[ev_type] >= MAX_EVENTS_PER_WINDOW:
                    continue
                counts_per_type_window[ev_type] += 1

            w = SIGNAL_WEIGHTS.get(ev_type, 1.0)
            q = SOURCE_RELIABILITY.get(ev.source, 0.50)
            w_tilde = min(0.99, (w / W_MAX) * q)
            decay = 1.0 if ev.is_manual_explicit else math.exp(-decay_lambda * age_days)
            prod_score *= 1.0 - (w_tilde * decay)
            distinct_sources.add(ev.source)

        score = max(0.0, min(1.0, 1.0 - prod_score))
        if score <= 1e-6:
            continue

        prod_conf = 1.0
        for src in distinct_sources:
            prod_conf *= 1.0 - SOURCE_RELIABILITY.get(src, 0.50)
        node_conf = max(0.0, min(1.0, 1.0 - prod_conf))

        nodes.append(
            InterestNodeScore(
                category=cat,
                subcategory=sub,
                score=round(score, 6),
                confidence=round(node_conf, 6),
                sources=sorted(distinct_sources),
                active=True,
            )
        )

    # Separate category negative penalty π(cat)
    neg_penalties: dict[str, float] = {}
    all_neg_cats = set(negative_by_cat.keys()) | set(skips_by_cat.keys())
    for cat in all_neg_cats:
        prod_neg = 1.0
        for ev in negative_by_cat.get(cat, []):
            age_days = max(0.0, (ref_now - ev.occurred_at).total_seconds() / 86_400.0)
            w = SIGNAL_WEIGHTS.get(ev.event_type.lower(), 4.0)
            q = SOURCE_RELIABILITY.get(ev.source, 0.60)
            w_tilde = min(0.99, (w / W_MAX) * q)
            decay = math.exp(-decay_lambda * age_days)
            prod_neg *= 1.0 - (w_tilde * decay)
        pi_val = 1.0 - prod_neg

        # Repeated skips only apply weak negative penalty (<= 0.20) after >= 5 skips in 14d
        # with zero positive engagement in that category. A single skip is NEVER a dislike.
        if skips_by_cat.get(cat, 0) >= SKIP_THRESHOLD_COUNT and cat not in engaged_cats_14d:
            skip_pen = min(MAX_SKIP_NEGATIVE_PENALTY, 0.04 * skips_by_cat[cat])
            pi_val = max(pi_val, skip_pen)

        if pi_val > 1e-6:
            neg_penalties[cat] = round(max(0.0, min(1.0, pi_val)), 6)

    if not nodes and not neg_penalties:
        return UserInterestProfileInput(status=ProfileStatus.EMPTY)

    sum_s = sum(n.score for n in nodes)
    if sum_s > 0:
        weighted_conf = sum(n.score * n.confidence for n in nodes) / sum_s
        profile_conf = weighted_conf * min(1.0, len(nodes) / 3.0)
    else:
        profile_conf = 0.0

    return UserInterestProfileInput(
        status=ProfileStatus.OK,
        nodes=nodes,
        profile_confidence=round(max(0.0, min(1.0, profile_conf)), 6),
        category_negative_penalties=neg_penalties,
    )
