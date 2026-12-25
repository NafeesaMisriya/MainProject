"""Pure, deterministic 10-stage canonical RouteWise v2 recommendation engine (ALG-1..ALG-5).

Zero network calls live here; Google Places & Routes clients feed normalized candidates
into `evaluate_recommendations()`. Every equation adheres strictly to:
`docs/architecture/ROUTEWISE_ALGORITHMS_AND_EQUATIONS.md`.
"""

from __future__ import annotations

import math
from collections.abc import Sequence
from dataclasses import dataclass
from datetime import UTC, datetime

from app.providers.google_maps.polyline import bearing_degrees, haversine_meters
from app.services.recommendations.models import (
    CandidateInput,
    MovementState,
    ProfileStatus,
    RankedRecommendation,
    RecommendationDecision,
    RejectionRecord,
    ScoreBreakdown,
    SelectionOutcome,
    TravelMode,
    UserInterestProfileInput,
    UserPreferencesInput,
)
from app.services.recommendations.taxonomy import (
    map_google_place_types,
    normalize_category_and_sub,
    strategy_name_for_category,
)


@dataclass(frozen=True, slots=True)
class StrategyWeights:
    w_p: float
    w_r: float
    w_q: float
    w_o: float
    w_c: float
    w_n: float
    alpha_max: float


# Locked ALG-1 6-factor travel-only category strategies (each row sums to 1.00; no F inside B)
CATEGORY_STRATEGIES: dict[str, StrategyWeights] = {
    "default": StrategyWeights(0.31, 0.29, 0.09, 0.09, 0.13, 0.09, 0.25),
    "restaurant_cafe": StrategyWeights(0.28, 0.24, 0.17, 0.13, 0.13, 0.05, 0.25),
    "tourist_attraction": StrategyWeights(0.19, 0.25, 0.15, 0.10, 0.15, 0.16, 0.25),
    "nature_outdoor": StrategyWeights(0.18, 0.24, 0.14, 0.10, 0.18, 0.16, 0.25),
    "shopping": StrategyWeights(0.25, 0.26, 0.14, 0.15, 0.14, 0.06, 0.20),
    "entertainment": StrategyWeights(0.24, 0.22, 0.15, 0.14, 0.16, 0.09, 0.25),
    "fuel_station": StrategyWeights(0.06, 0.50, 0.05, 0.22, 0.17, 0.00, 0.00),
    "rest_stop": StrategyWeights(0.26, 0.42, 0.05, 0.11, 0.16, 0.00, 0.05),
}

# Time-of-day context lookup table (local hour bucket -> category -> fit in [0, 1])
_TIME_CONTEXT: dict[str, dict[str, float]] = {
    "morning": {
        "cafes": 1.0,
        "food": 0.85,
        "nature": 0.90,
        "travel": 0.80,
        "fuel": 0.85,
        "rest_stop": 0.80,
        "shopping": 0.45,
        "entertainment": 0.35,
    },
    "midday": {
        "food": 1.0,
        "travel": 0.90,
        "shopping": 0.85,
        "nature": 0.75,
        "cafes": 0.70,
        "fuel": 0.85,
        "rest_stop": 0.85,
        "entertainment": 0.70,
    },
    "afternoon": {
        "cafes": 0.95,
        "travel": 0.90,
        "nature": 0.95,
        "shopping": 0.90,
        "entertainment": 0.85,
        "food": 0.70,
        "fuel": 0.85,
        "rest_stop": 0.85,
    },
    "evening": {
        "food": 1.0,
        "entertainment": 0.95,
        "shopping": 0.85,
        "cafes": 0.75,
        "fuel": 0.85,
        "rest_stop": 0.85,
        "nature": 0.40,
        "travel": 0.55,
    },
    "night": {
        "fuel": 1.0,
        "rest_stop": 1.0,
        "food": 0.75,
        "cafes": 0.45,
        "entertainment": 0.50,
        "shopping": 0.25,
        "nature": 0.15,
        "travel": 0.20,
    },
}

_KNOWN_CHAIN_TOKENS = frozenset(
    {
        "starbucks",
        "mcdonalds",
        "kfc",
        "dominos",
        "subway",
        "indian oil",
        "bharat petroleum",
        "hindustan petroleum",
        "hpcl",
        "bpcl",
        "iocl",
        "shell",
    }
)


@dataclass(frozen=True, slots=True)
class EngineConfig:
    config_version: str = "v2.0-alg1-5"
    q_unknown_prior: float = 0.50  # ALG-2 conservative unknown quality prior
    bayesian_m: float = 50.0
    bayesian_mu_default: float = 3.8
    explore_decay_d0_meters: float = 1500.0
    detour_gamma: float = 1.5
    novelty_tau_days: float = 14.0
    parent_propagation_rho: float = 0.40
    profile_c_full: float = 0.70
    negative_beta: float = 0.15
    mmr_lambda: float = 0.80
    hysteresis_bonus: float = 0.02
    repeat_category_penalty: float = 0.05
    softmax_temperature: float = 0.05
    theta_score: float = 0.55
    theta_confidence: float = 0.35
    winner_margin_delta: float = 0.03
    corridor_tortuosity_kc: float = 1.3


def _clip(value: float, low: float = 0.0, high: float = 1.0) -> float:
    return max(low, min(high, value))


def _normalize_name(name: str) -> str:
    return " ".join(
        ch for ch in "".join(c.lower() if c.isalnum() else " " for c in name).split() if ch
    )


def _jaro_winkler(s1: str, s2: str) -> float:
    if s1 == s2:
        return 1.0
    if not s1 or not s2:
        return 0.0
    max_dist = max(0, max(len(s1), len(s2)) // 2 - 1)
    s1_matches = [False] * len(s1)
    s2_matches = [False] * len(s2)
    matches = 0
    for i, ch in enumerate(s1):
        start = max(0, i - max_dist)
        end = min(len(s2), i + max_dist + 1)
        for j in range(start, end):
            if not s2_matches[j] and ch == s2[j]:
                s1_matches[i] = True
                s2_matches[j] = True
                matches += 1
                break
    if matches == 0:
        return 0.0
    t = 0
    k = 0
    for i in range(len(s1)):
        if s1_matches[i]:
            while not s2_matches[k]:
                k += 1
            if s1[i] != s2[k]:
                t += 1
            k += 1
    jaro = (matches / len(s1) + matches / len(s2) + (matches - t / 2) / matches) / 3.0
    prefix = 0
    for c1, c2 in zip(s1, s2, strict=False):
        if c1 == c2 and prefix < 4:
            prefix += 1
        else:
            break
    return jaro + 0.1 * prefix * (1.0 - jaro)


def _name_similarity(n1: str, n2: str) -> float:
    a = _normalize_name(n1)
    b = _normalize_name(n2)
    if not a or not b:
        return 0.0
    t1 = set(a.split())
    t2 = set(b.split())
    jaccard = len(t1 & t2) / len(t1 | t2) if (t1 or t2) else 0.0
    return max(_jaro_winkler(a, b), jaccard)


def _field_completeness_count(c: CandidateInput) -> int:
    p = c.place
    return sum(
        1
        for v in (
            p.rating,
            p.review_count,
            p.open_now,
            p.price_level,
            p.formatted_address,
            p.primary_type,
        )
        if v is not None
    )


def deduplicate_candidates(candidates: Sequence[CandidateInput]) -> list[CandidateInput]:
    """Stage 2: Deterministic candidate de-duplication with chain-branch guard (Part B.6)."""
    merged: list[CandidateInput] = []
    for cand in candidates:
        cand_cat, _ = map_google_place_types(cand.place.primary_type, cand.place.provider_types)
        cand_norm = _normalize_name(cand.place.name)
        is_chain = any(tok in cand_norm for tok in _KNOWN_CHAIN_TOKENS)

        match_idx: int | None = None
        for idx, existing in enumerate(merged):
            if existing.place.place_id == cand.place.place_id:
                match_idx = idx
                break
            ex_cat, _ = map_google_place_types(
                existing.place.primary_type, existing.place.provider_types
            )
            if ex_cat != cand_cat:
                continue
            dist = haversine_meters(
                existing.place.latitude,
                existing.place.longitude,
                cand.place.latitude,
                cand.place.longitude,
            )
            radius_limit = 25.0 if is_chain else 60.0
            if (
                dist <= radius_limit
                and _name_similarity(existing.place.name, cand.place.name) >= 0.85
            ):
                match_idx = idx
                break

        if match_idx is None:
            merged.append(cand)
            continue

        existing = merged[match_idx]
        # Keep higher completeness candidate (tie-break: lexicographically smaller place_id)
        ex_key = (_field_completeness_count(existing), existing.place.place_id)
        ca_key = (_field_completeness_count(cand), cand.place.place_id)
        primary, secondary = (
            (existing, cand)
            if (ex_key[0] > ca_key[0] or (ex_key[0] == ca_key[0] and ex_key[1] <= ca_key[1]))
            else (cand, existing)
        )

        # Backfill None fields without averaging ratings (keep higher vote count)
        p1, p2 = primary.place, secondary.place
        use_p2_rating = (p1.rating is None and p2.rating is not None) or (
            p1.rating is not None
            and p2.rating is not None
            and (p2.review_count or 0) > (p1.review_count or 0)
        )
        updated_place = p1.model_copy(
            update={
                "rating": p2.rating if use_p2_rating else p1.rating,
                "review_count": p2.review_count if use_p2_rating else p1.review_count,
                "price_level": p1.price_level if p1.price_level is not None else p2.price_level,
                "open_now": p1.open_now if p1.open_now is not None else p2.open_now,
                "formatted_address": p1.formatted_address or p2.formatted_address,
                "provider_types": sorted(set(p1.provider_types) | set(p2.provider_types)),
                "cuisine_tags": sorted(set(p1.cuisine_tags) | set(p2.cuisine_tags)),
                "dietary_tags": sorted(set(p1.dietary_tags) | set(p2.dietary_tags)),
            }
        )
        merged[match_idx] = primary.model_copy(
            update={
                "place": updated_place,
                "detour_distance_meters": (
                    primary.detour_distance_meters
                    if primary.detour_distance_meters is not None
                    else secondary.detour_distance_meters
                ),
                "detour_duration_seconds": (
                    primary.detour_duration_seconds
                    if primary.detour_duration_seconds is not None
                    else secondary.detour_duration_seconds
                ),
            }
        )
    return merged


def filter_hard_eligibility(
    candidates: Sequence[CandidateInput],
    *,
    mode: TravelMode,
    movement_state: MovementState,
    preferences: UserPreferencesInput,
    config: EngineConfig = EngineConfig(),
) -> tuple[list[CandidateInput], list[RejectionRecord]]:
    """Stage 3: Pure 3-valued hard eligibility filter (Invariant I-1 / Rule R10).

    Only verified FAIL removes a candidate; UNKNOWN passes except invalid coords/name.
    """
    eligible: list[CandidateInput] = []
    rejected: list[RejectionRecord] = []

    excluded_norm = {
        normalize_category_and_sub(c)[0] for c in preferences.excluded_categories if c.strip()
    }
    diet_req = {d.strip().lower() for d in preferences.dietary_restrictions if d.strip()}
    corridor_half_width = preferences.max_detour_meters / (2.0 * config.corridor_tortuosity_kc)
    m_ahead = (
        150.0
        if (mode == TravelMode.DESTINATION_ACTIVE and movement_state == MovementState.MOVING)
        else -50.0
    )  # ALG-4: 150 m when actively moving, -50 m when stationary or previewing

    for cand in candidates:
        p = cand.place
        reason: str | None = None

        if not p.place_id.strip() or not p.name.strip():
            reason = "INSUFFICIENT_INFO"
        elif not (-90.0 <= p.latitude <= 90.0 and -180.0 <= p.longitude <= 180.0) or (
            p.latitude == 0.0 and p.longitude == 0.0
        ):
            reason = "INVALID_COORDS"
        elif p.business_status in {"CLOSED_PERMANENTLY", "CLOSED_TEMPORARILY"}:
            reason = "PERMANENTLY_CLOSED_OR_UNSAFE"
        elif cand.is_completed_or_planned:
            reason = "ALREADY_DONE"
        elif cand.is_suppressed:
            reason = "USER_SUPPRESSED"
        else:
            cat, _ = map_google_place_types(p.primary_type, p.provider_types)
            if cat in excluded_norm:
                reason = "EXCLUDED_CATEGORY"
            elif p.open_now is False:
                reason = "CLOSED_AT_ETA"
            elif (
                preferences.max_price_level is not None
                and p.price_level is not None
                and p.price_level > preferences.max_price_level
            ):
                reason = "EXCEEDS_BUDGET"
            elif mode == TravelMode.EXPLORE:
                if (
                    cand.gps_distance_meters is not None
                    and cand.gps_distance_meters > preferences.preferred_radius_meters
                ):
                    reason = "OUTSIDE_AREA"
            else:
                # Destination preview / active
                if (
                    cand.corridor_distance_meters is not None
                    and cand.corridor_distance_meters > max(corridor_half_width, 2000.0)
                ):
                    reason = "OUTSIDE_AREA"
                elif cand.along_route_meters is not None and cand.along_route_meters < m_ahead:
                    reason = "NOT_AHEAD"
                elif (
                    cand.detour_duration_seconds is not None
                    and cand.detour_duration_seconds > preferences.max_detour_minutes * 60
                ):
                    reason = "EXCEEDS_MAX_DETOUR"
                elif (
                    cand.detour_distance_meters is not None
                    and cand.detour_distance_meters > preferences.max_detour_meters
                ):
                    reason = "EXCEEDS_MAX_DETOUR"

            # Strict dietary contradiction check (3-valued: unknown passes, verified conflict fails)
            if reason is None and preferences.strict_dietary and diet_req and cat == "food":
                lower_types = {t.lower() for t in p.provider_types}
                lower_name = p.name.lower()
                if "vegetarian" in diet_req or "vegan" in diet_req:
                    non_veg_types = {"steak_house", "seafood_restaurant", "barbecue_restaurant"}
                    if (lower_types & non_veg_types) or any(
                        tok in lower_name for tok in ("steakhouse", "butcher", "seafood")
                    ):
                        reason = "STRICT_DIET_VIOLATION"

        if reason is not None:
            rejected.append(RejectionRecord(place_id=p.place_id, place_name=p.name, reason=reason))
        else:
            eligible.append(cand)

    return eligible, rejected


def _local_time_bucket(local_hour: int) -> str:
    if 6 <= local_hour < 11:
        return "morning"
    if 11 <= local_hour < 15:
        return "midday"
    if 15 <= local_hour < 18:
        return "afternoon"
    if 18 <= local_hour < 22:
        return "evening"
    return "night"


def _compute_interest_cosine(
    *,
    category: str,
    subcategory: str | None,
    profile: UserInterestProfileInput,
    rho: float,
) -> tuple[float | None, list[str], list[str]]:
    """Stage 5: Sparse cosine similarity I(p) in [0, 1] with parent propagation ρ = 0.4."""
    if profile.status != ProfileStatus.OK or not profile.nodes:
        return (None, [], [])
    if category == "unmapped":
        return (0.0, [], [])

    # Build user vector U with parent propagation
    u_vec: dict[str, float] = {}
    node_sources: dict[str, list[str]] = {}
    for node in profile.nodes:
        if not node.active:
            continue
        weight = node.score * node.confidence
        if weight <= 0.0:
            continue
        cat_key = node.category
        if node.subcategory:
            sub_key = f"{node.category}/{node.subcategory}"
            u_vec[sub_key] = max(u_vec.get(sub_key, 0.0), weight)
            node_sources[sub_key] = list(node.sources)
            u_vec[cat_key] = max(u_vec.get(cat_key, 0.0), rho * weight)
            node_sources.setdefault(cat_key, list(node.sources))
        else:
            u_vec[cat_key] = max(u_vec.get(cat_key, 0.0), weight)
            node_sources[cat_key] = list(node.sources)

    norm_u = math.sqrt(sum(v * v for v in u_vec.values()))
    if norm_u <= 1e-12:
        return (None, [], [])

    # Build place vector V(p) with parent propagation
    v_vec: dict[str, float] = {}
    if subcategory:
        v_vec[f"{category}/{subcategory}"] = 1.0
        v_vec[category] = max(v_vec.get(category, 0.0), rho)
    else:
        v_vec[category] = 1.0

    norm_v = math.sqrt(sum(v * v for v in v_vec.values()))
    if norm_v <= 1e-12:
        return (0.0, [], [])

    dot = 0.0
    matched: list[str] = []
    sources: set[str] = set()
    for key, v_val in v_vec.items():
        u_val = u_vec.get(key, 0.0)
        if u_val > 0.0:
            dot += u_val * v_val
            matched.append(key)
            sources.update(node_sources.get(key, []))

    sim = _clip(dot / (norm_u * norm_v))
    return (sim, sorted(set(matched)), sorted(sources))


def _build_truthful_explanation(
    *,
    mode: TravelMode,
    cand: CandidateInput,
    category: str,
    breakdown: ScoreBreakdown,
    matched_interests: Sequence[str],
    outcome_cautious: bool = False,
) -> str:
    """Stage 19: Construct a concise, 100% factual explanation with zero fabricated metadata."""
    parts: list[str] = []
    if mode == TravelMode.EXPLORE:
        if cand.gps_distance_meters is not None:
            parts.append(f"{_fmt_dist(cand.gps_distance_meters)} nearby")
    else:
        if cand.detour_duration_seconds is not None:
            mins = max(1, round(cand.detour_duration_seconds / 60))
            parts.append(f"+{mins} min detour")
        elif cand.along_route_meters is not None and cand.along_route_meters >= 0:
            parts.append(f"{_fmt_dist(cand.along_route_meters)} ahead along route")
        elif cand.gps_distance_meters is not None:
            parts.append(f"{_fmt_dist(cand.gps_distance_meters)} away")

    if cand.place.rating is not None and cand.place.review_count is not None:
        parts.append(f"rated {cand.place.rating:.1f} ({cand.place.review_count} reviews)")
    if cand.place.open_now is True:
        parts.append("open now")
    if matched_interests and breakdown.alpha > 0:
        label = matched_interests[0].replace("/", " / ").replace("_", " ")
        parts.append(f"matches your {label} interest")
    elif category != "unmapped" and breakdown.preference_score >= 0.7:
        parts.append(f"matches your {category.replace('_', ' ')} preference")

    if not parts:
        return "Candidate near your travel area"
    prefix = "Option to consider: " if outcome_cautious else ""
    return prefix + ", ".join(parts)


def _fmt_dist(meters: float) -> str:
    if meters < 1000.0:
        return f"{int(round(meters))} m"
    return f"{meters / 1000.0:.1f} km"


def _mmr_order(
    ranked: Sequence[RankedRecommendation],
    *,
    lambda_m: float,
    limit: int,
) -> list[RankedRecommendation]:
    """Stage 7: Maximal Marginal Relevance diversification preserving #1 winner."""
    if len(ranked) <= 2:
        return list(ranked[:limit])

    selected: list[RankedRecommendation] = [ranked[0]]
    remaining = list(ranked[1:])

    while remaining and len(selected) < limit:
        best_idx = 0
        best_val = -float("inf")
        for idx, cand in enumerate(remaining):
            max_sim = 0.0
            for chosen in selected:
                if (
                    cand.canonical_category == chosen.canonical_category
                    and cand.canonical_subcategory is not None
                    and cand.canonical_subcategory == chosen.canonical_subcategory
                ):
                    sim = 1.0
                elif cand.canonical_category == chosen.canonical_category:
                    sim = 0.5
                else:
                    sim = 0.0
                if sim > max_sim:
                    max_sim = sim
            mmr = lambda_m * cand.breakdown.final_score - (1.0 - lambda_m) * max_sim
            if mmr > best_val:
                best_val = mmr
                best_idx = idx
        selected.append(remaining.pop(best_idx))

    return selected


def evaluate_recommendations(
    *,
    candidates: Sequence[CandidateInput],
    mode: TravelMode,
    preferences: UserPreferencesInput,
    interest_profile: UserInterestProfileInput,
    local_hour: int = 12,
    movement_state: MovementState = MovementState.STATIONARY,
    user_lat: float | None = None,
    user_lng: float | None = None,
    user_heading_deg: float | None = None,
    user_speed_mps: float | None = None,
    currently_selected_place_id: str | None = None,
    recent_announced_categories: Sequence[str] = (),
    max_results: int = 15,
    config: EngineConfig = EngineConfig(),
    now: datetime | None = None,
) -> RecommendationDecision:
    """Execute the complete canonical 10-stage RouteWise v2 recommendation pipeline."""
    eval_now = now or datetime.now(UTC)

    # Respect personalisation_enabled toggle cleanly (ALG-1)
    effective_profile = (
        interest_profile
        if preferences.personalisation_enabled
        else UserInterestProfileInput(status=ProfileStatus.DISABLED)
    )
    fallback_used = effective_profile.status == ProfileStatus.LOAD_ERROR

    # Stage 2: Deduplicate
    deduped = deduplicate_candidates(candidates)

    # Stage 3: Hard Eligibility Filter
    eligible, rejected = filter_hard_eligibility(
        deduped,
        mode=mode,
        movement_state=movement_state,
        preferences=preferences,
        config=config,
    )

    if not eligible:
        return RecommendationDecision(
            mode=mode,
            outcome=SelectionOutcome.NONE,
            profile_status=effective_profile.status,
            fallback_used=fallback_used,
            best_recommendation=None,
            recommendations=[],
            rejected=rejected,
            config_version=config.config_version,
            evaluated_at=eval_now,
        )

    # Pool mean rating if >= 30 rated places exist (Eq. B.11)
    rated_vals = [c.place.rating for c in eligible if c.place.rating is not None]
    mu = (
        (sum(rated_vals) / len(rated_vals)) if len(rated_vals) >= 30 else config.bayesian_mu_default
    )

    pref_cats = {
        normalize_category_and_sub(c)[0] for c in preferences.preferred_categories if c.strip()
    }
    pref_cuisines = {c.strip().lower() for c in preferences.preferred_cuisines if c.strip()}
    pref_diets = {d.strip().lower() for d in preferences.dietary_restrictions if d.strip()}
    time_bucket = _local_time_bucket(local_hour % 24)
    heading_usable = (
        mode == TravelMode.EXPLORE
        and user_heading_deg is not None
        and user_lat is not None
        and user_lng is not None
        and (user_speed_mps or 0.0) >= 3.0
    )

    scored_items: list[RankedRecommendation] = []
    for cand in eligible:
        p = cand.place
        cat, sub = map_google_place_types(p.primary_type, p.provider_types)
        unmapped = cat == "unmapped"
        strategy_key = strategy_name_for_category(cat)
        w = CATEGORY_STRATEGIES[strategy_key]
        unknown_fields: list[str] = []

        # P: Explicit Preference Match (B.9)
        if not pref_cats:
            cat_match = 0.5
        elif cat in pref_cats:
            cat_match = 1.0 if sub is not None else 0.9
        else:
            cat_match = 0.2

        attr_scores: list[float] = []
        if pref_cuisines and p.cuisine_tags:
            attr_scores.append(1.0 if (set(p.cuisine_tags) & pref_cuisines) else 0.2)
        if pref_diets and p.dietary_tags:
            attr_scores.append(1.0 if (set(p.dietary_tags) & pref_diets) else 0.3)
        if preferences.max_price_level is not None and p.price_level is not None:
            attr_scores.append(1.0 if p.price_level <= preferences.max_price_level else 0.0)
        attr_match = (sum(attr_scores) / len(attr_scores)) if attr_scores else 0.5
        s_p = _clip(0.5 * cat_match + 0.5 * attr_match)

        # R: Route / Proximity Suitability (B.10)
        if mode == TravelMode.EXPLORE:
            if cand.gps_distance_meters is not None:
                prox = math.exp(-cand.gps_distance_meters / config.explore_decay_d0_meters)
                if heading_usable and user_lat is not None and user_lng is not None:
                    brg = bearing_degrees(user_lat, user_lng, p.latitude, p.longitude)
                    diff = abs((user_heading_deg or 0.0) - brg)
                    angle_diff = min(diff, 360.0 - diff)
                    dir_score = max(0.0, 1.0 - angle_diff / 180.0)
                    s_r = _clip(0.75 * prox + 0.25 * dir_score)
                else:
                    s_r = _clip(prox)
            else:
                s_r = 0.5
        else:
            if cand.detour_duration_seconds is not None:
                ratio = cand.detour_duration_seconds / max(
                    1.0, preferences.max_detour_minutes * 60.0
                )
                s_r = _clip(1.0 - (ratio**config.detour_gamma))
            elif cand.corridor_distance_meters is not None:
                s_r = _clip(
                    1.0 - cand.corridor_distance_meters / max(500.0, preferences.max_detour_meters)
                )
                unknown_fields.append("exact_detour")
            else:
                s_r = 0.5
                unknown_fields.append("exact_detour")

        # Q: Bayesian Quality (ALG-2: missing rating/votes -> conservative Q_UNKNOWN_PRIOR = 0.50)
        if p.rating is not None and p.review_count is not None:
            r_tilde = (p.review_count * p.rating + config.bayesian_m * mu) / (
                p.review_count + config.bayesian_m
            )
            s_q = _clip((r_tilde - 1.0) / 4.0)
        else:
            s_q = config.q_unknown_prior
            unknown_fields.append("rating")

        # O: Opening Fit
        if p.open_now is True:
            s_o = 1.0
        elif p.open_now is False:
            s_o = 0.0
        else:
            s_o = 0.5
            unknown_fields.append("opening_hours")

        # C: Time-of-Day Context Fit
        s_c = _TIME_CONTEXT[time_bucket].get(cat, 0.5)

        # N: Novelty
        if cand.previously_announced_days_ago is None:
            s_n = 1.0
        else:
            s_n = _clip(
                1.0 - math.exp(-cand.previously_announced_days_ago / config.novelty_tau_days)
            )

        # 6-Factor Travel-Only Base Score B (ALG-1)
        base_score = _clip(
            w.w_p * s_p + w.w_r * s_r + w.w_q * s_q + w.w_o * s_o + w.w_c * s_c + w.w_n * s_n
        )

        # Mode-aware completeness κ (ALG-4) and freshness EC
        known_rating = p.rating is not None and p.review_count is not None
        known_hours = p.open_now is not None
        known_cat = not unmapped
        if mode == TravelMode.EXPLORE:
            kappa = sum((known_rating, known_hours, known_cat)) / 3.0
        else:
            known_detour = cand.detour_duration_seconds is not None
            kappa = sum((known_rating, known_hours, known_detour, known_cat)) / 4.0

        age_days = max(0.0, (eval_now - p.provenance.retrieved_at).total_seconds() / 86_400.0)
        phi_bar = math.exp(-age_days / 90.0)
        ec = _clip(kappa * (0.5 + 0.5 * phi_bar))

        # Stage 5 & 6: Interest similarity I(p), per-candidate α(p), and β_eff * π(p) (ALG-1, ALG-5)
        interest_sim, matched_interests, evidence_sources = _compute_interest_cosine(
            category=cat,
            subcategory=sub,
            profile=effective_profile,
            rho=config.parent_propagation_rho,
        )

        if effective_profile.status != ProfileStatus.OK:
            # Strict ALG-1 guarantee: personalisation OFF disables BOTH alpha AND beta*pi => S == B
            alpha_p = 0.0
            beta_eff = 0.0
            neg_pi = 0.0
            final_score = base_score
        else:
            beta_eff = config.negative_beta
            neg_pi = _clip(effective_profile.category_negative_penalties.get(cat, 0.0))
            if interest_sim is None:
                alpha_p = 0.0
                final_score = _clip(base_score - beta_eff * neg_pi)
            else:
                alpha_p = w.alpha_max * min(
                    1.0, effective_profile.profile_confidence / max(1e-6, config.profile_c_full)
                )
                final_score = _clip(
                    (1.0 - alpha_p) * base_score + alpha_p * interest_sim - beta_eff * neg_pi
                )

        # Clamped anti-flicker hysteresis & voice category repeat penalty (ALG-5)
        if currently_selected_place_id and p.place_id == currently_selected_place_id:
            final_score = _clip(final_score + config.hysteresis_bonus)
        repeat_count = sum(1 for rc in recent_announced_categories[-3:] if rc == cat)
        if repeat_count > 0:
            final_score = _clip(final_score - config.repeat_category_penalty * repeat_count)

        breakdown = ScoreBreakdown(
            category_strategy=strategy_key,
            base_score=round(base_score, 6),
            preference_score=round(s_p, 6),
            route_score=round(s_r, 6),
            quality_score=round(s_q, 6),
            opening_score=round(s_o, 6),
            context_score=round(s_c, 6),
            novelty_score=round(s_n, 6),
            interest_similarity=round(interest_sim, 6) if interest_sim is not None else None,
            negative_penalty=round(neg_pi, 6),
            alpha=round(alpha_p, 6),
            beta_eff=round(beta_eff, 6),
            final_score=round(final_score, 6),
            completeness_kappa=round(kappa, 6),
            evidence_confidence=round(ec, 6),
            unknown_fields=unknown_fields,
        )

        explanation = _build_truthful_explanation(
            mode=mode,
            cand=cand,
            category=cat,
            breakdown=breakdown,
            matched_interests=matched_interests,
        )

        scored_items.append(
            RankedRecommendation(
                place=p,
                canonical_category=cat,
                canonical_subcategory=sub,
                unmapped=unmapped,
                gps_distance_meters=cand.gps_distance_meters,
                along_route_meters=cand.along_route_meters,
                detour_distance_meters=cand.detour_distance_meters,
                detour_duration_seconds=cand.detour_duration_seconds,
                breakdown=breakdown,
                explanation=explanation,
                matched_interests=matched_interests,
                evidence_sources=evidence_sources,
            )
        )

    # Stage 7: Null-safe deterministic 5-tuple sort (ALG-5)
    def _sort_key(item: RankedRecommendation) -> tuple[float, float, float, float, str]:
        d_tie = (
            float(item.detour_duration_seconds)
            if item.detour_duration_seconds is not None
            else (
                float(item.gps_distance_meters)
                if item.gps_distance_meters is not None
                else float("inf")
            )
        )
        return (
            -round(item.breakdown.final_score, 6),
            -round(item.breakdown.base_score, 6),
            -round(item.breakdown.completeness_kappa, 6),
            d_tie,
            item.place.place_id,
        )

    ranked_sorted = sorted(scored_items, key=_sort_key)

    # Stage 8: Best-POI Selection & Confidence Gate (Part E + ALG-4)
    winner = ranked_sorted[0]
    top_pool = ranked_sorted[:5]
    if len(ranked_sorted) == 1:
        margin = winner.breakdown.final_score - config.theta_score
        top_prob = 0.5 + 0.5 * _clip((winner.breakdown.final_score - config.theta_score) / 0.25)
    else:
        margin = winner.breakdown.final_score - ranked_sorted[1].breakdown.final_score
        s_max = max(item.breakdown.final_score for item in top_pool)
        exps = [
            math.exp((item.breakdown.final_score - s_max) / config.softmax_temperature)
            for item in top_pool
        ]
        top_prob = exps[0] / sum(exps)

    winner_conf = _clip(winner.breakdown.evidence_confidence * top_prob)
    dest_needs_detour = mode != TravelMode.EXPLORE and winner.detour_duration_seconds is None

    if winner.breakdown.final_score < config.theta_score or dest_needs_detour:
        outcome = SelectionOutcome.LIST_ONLY
    elif winner_conf >= config.theta_confidence and margin >= config.winner_margin_delta:
        outcome = SelectionOutcome.ANNOUNCE_CONFIDENT
    else:
        outcome = SelectionOutcome.ANNOUNCE_CAUTIOUS

    announceable = outcome in {
        SelectionOutcome.ANNOUNCE_CONFIDENT,
        SelectionOutcome.ANNOUNCE_CAUTIOUS,
    }
    if announceable:
        updated_winner = winner.model_copy(
            update={
                "eligible_for_announcement": True,
                "explanation": (
                    f"Option to consider: {winner.explanation}"
                    if outcome == SelectionOutcome.ANNOUNCE_CAUTIOUS
                    and not winner.explanation.startswith("Option to consider:")
                    else winner.explanation
                ),
            }
        )
        ranked_sorted[0] = updated_winner
        winner = updated_winner

    # Stage 7b: MMR display diversification (preserving #1 winner)
    display_list = _mmr_order(ranked_sorted, lambda_m=config.mmr_lambda, limit=max_results)

    return RecommendationDecision(
        mode=mode,
        outcome=outcome,
        profile_status=effective_profile.status,
        fallback_used=fallback_used,
        best_recommendation=winner,
        recommendations=display_list,
        rejected=rejected,
        winner_margin=round(margin, 6),
        top_probability=round(top_prob, 6),
        winner_confidence=round(winner_conf, 6),
        config_version=config.config_version,
        evaluated_at=eval_now,
    )
