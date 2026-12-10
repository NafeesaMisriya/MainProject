"""Deterministic, explainable, open-data-aware recommendation engine."""

from dataclasses import dataclass

from app.schemas.place import CanonicalPlace
from app.schemas.preferences import DEFAULT_CATEGORIES, UserPreferencesSchema
from app.schemas.recommendation import RecommendationItem, ScoreComponent


@dataclass(frozen=True)
class ExploreWeights:
    """Configurable Explore scoring weights (sum = 1.0)."""

    preference: float = 0.28
    distance: float = 0.26
    quality: float = 0.08
    opening: float = 0.08
    time_context: float = 0.12
    novelty: float = 0.08
    feedback_affinity: float = 0.10


TRIP_PURPOSE_CATEGORIES: dict[str, list[str]] = {
    "quick_stop": ["cafe", "fuel", "rest_area", "parking"],
    "meal": ["restaurant", "cafe", "special_food"],
    "sightseeing": ["tourist_attraction", "scenic"],
    "emergency": ["hospital", "pharmacy", "fuel"],
    "family": ["restaurant", "tourist_attraction", "scenic", "rest_area"],
}

CONTEXT_PRESET_CATEGORIES: dict[str, list[str]] = {
    "morning_coffee": ["cafe", "fuel"],
    "lunch": ["restaurant", "special_food", "cafe"],
    "evening_snacks": ["cafe", "special_food", "scenic"],
    "late_night": ["pharmacy", "hospital", "fuel", "restaurant"],
    "weekend_leisure": ["tourist_attraction", "scenic", "cafe", "shopping"],
}


def bayesian_rating_score(
    rating: float | None,
    review_count: int | None,
    prior_mean: float = 3.8,
    prior_weight: int = 25,
) -> float:
    """Normalize rating using Bayesian shrinkage; neutral 0.5 when unavailable."""
    if rating is None:
        return 0.5
    v = max(0, review_count or 0)
    adjusted = ((v / (v + prior_weight)) * rating) + (
        (prior_weight / (v + prior_weight)) * prior_mean
    )
    return max(0.0, min(1.0, adjusted / 5.0))


def _time_context_categories(local_hour: int | None) -> set[str]:
    if local_hour is None:
        return set()
    if 6 <= local_hour < 11:
        return {"cafe", "fuel", "rest_area"}
    if 11 <= local_hour < 15:
        return {"restaurant", "special_food", "cafe"}
    if 15 <= local_hour < 19:
        return {"cafe", "scenic", "tourist_attraction", "shopping"}
    if 19 <= local_hour < 22:
        return {"restaurant", "special_food", "hotel"}
    return {"pharmacy", "hospital", "fuel", "hotel"}


def _format_distance_label(distance_meters: float | None) -> str | None:
    if distance_meters is None:
        return None
    if distance_meters < 1000:
        return f"~{int(round(distance_meters))} m away (straight-line)"
    return f"~{distance_meters / 1000.0:.1f} km away (straight-line)"


_FOOD_CATEGORIES = {"restaurant", "cafe", "special_food", "fast_food"}
_NON_VEG_CONTRADICTIONS = (
    "non-veg",
    "non veg",
    "nonveg",
    "steakhouse",
    "steak",
    "butcher",
    "seafood",
    "chicken",
    "beef",
    "pork",
    "mutton",
    "fish",
    "bbq",
)


def _dietary_tokens(diet: str) -> list[str]:
    tokens = [diet]
    if diet == "vegetarian":
        tokens.extend(["veg", "pure veg"])
    return tokens


def _matches_dietary_tags(place: CanonicalPlace, dietary: list[str]) -> bool:
    searchable = " ".join(
        [
            place.name.lower(),
            *(c.lower() for c in place.categories),
            *(d.lower() for d in place.dietary_tags),
        ]
    )
    for diet in dietary:
        if any(tok in searchable for tok in _dietary_tokens(diet)):
            return True
    return False


def _has_dietary_contradiction(place: CanonicalPlace, dietary: list[str]) -> bool:
    plant_based = {"vegetarian", "vegan", "jain"}
    if not any(d in plant_based for d in dietary):
        return False
    searchable = " ".join([place.name.lower(), *(c.lower() for c in place.categories)])
    if _matches_dietary_tags(place, dietary):
        # Explicitly labelled veg/vegetarian/vegan/jain takes precedence unless explicitly non-veg.
        if any(tok in searchable for tok in ("non-veg", "non veg", "nonveg")):
            return True
        return False
    return any(tok in searchable for tok in _NON_VEG_CONTRADICTIONS)


def _satisfies_budget(place: CanonicalPlace, preferences: UserPreferencesSchema) -> bool:
    """Enforce configured budget preference when place price_level is available."""
    budget = (preferences.price_preference or "").strip().lower()
    if not budget or budget == "any" or place.price_level is None:
        return True
    if budget == "budget":
        return place.price_level <= 1
    if budget == "moderate":
        return place.price_level <= 2
    if budget == "premium":
        return place.price_level >= 2
    return True


def _filter_by_dietary_and_budget(
    candidates: list[CanonicalPlace], preferences: UserPreferencesSchema
) -> list[CanonicalPlace]:
    """Enforce configured dietary and budget constraints as eligibility filters."""
    budget_ok = [p for p in candidates if _satisfies_budget(p, preferences)]
    dietary = [
        d.strip().lower()
        for d in (preferences.dietary_preferences or [])
        if d and d.strip()
    ]
    if not dietary:
        return budget_ok

    # 1. Remove explicit dietary contradictions on food venues.
    non_contradicting = [
        p
        for p in budget_ok
        if p.category.strip().lower() not in _FOOD_CATEGORIES
        or not _has_dietary_contradiction(p, dietary)
    ]

    # 2. If explicit dietary-matching food venues exist in the candidate pool,
    # strictly filter food venues to those matching places while keeping non-food categories.
    food_candidates = [
        p for p in non_contradicting if p.category.strip().lower() in _FOOD_CATEGORIES
    ]
    explicit_food_matches = [
        p for p in food_candidates if _matches_dietary_tags(p, dietary)
    ]
    if not explicit_food_matches:
        return non_contradicting

    explicit_ids = {p.place_id for p in explicit_food_matches}
    return [
        p
        for p in non_contradicting
        if p.category.strip().lower() not in _FOOD_CATEGORIES
        or p.place_id in explicit_ids
    ]


def _dietary_and_budget_bonus(
    place: CanonicalPlace, preferences: UserPreferencesSchema
) -> tuple[float, list[str]]:
    """Compute honest preference bonus from dietary tags/name and budget level (no fabrication)."""
    bonus = 0.0
    notes: list[str] = []
    dietary = [
        d.strip().lower()
        for d in (preferences.dietary_preferences or [])
        if d.strip()
    ]
    if dietary:
        searchable = " ".join(
            [place.name.lower(), *(c.lower() for c in place.categories)]
        )
        for diet in dietary:
            tokens = [diet]
            if diet == "vegetarian":
                tokens.extend(["veg", "pure veg"])
            if any(tok in searchable for tok in tokens):
                bonus += 0.12
                notes.append(f"Matches your {diet} preference")
                break

    budget = (preferences.price_preference or "any").strip().lower()
    if budget != "any" and place.price_level is not None:
        if (
            (budget == "budget" and place.price_level <= 1)
            or (budget == "moderate" and place.price_level == 2)
            or (budget == "premium" and place.price_level >= 3)
        ):
            bonus += 0.06
            notes.append(f"Fits your {budget} budget")
    return bonus, notes


def _normalize_preferred_categories(categories: list[str] | None) -> set[str]:
    """Trim whitespace, drop empty entries, and fall back to DEFAULT_CATEGORIES if empty."""
    cleaned = {c.strip().lower() for c in (categories or []) if c and c.strip()}
    return cleaned if cleaned else set(DEFAULT_CATEGORIES)


def _matches_allowed_categories(
    place: CanonicalPlace, allowed_categories: set[str]
) -> bool:
    """Return True if a place's primary category or tags match the active interest filter."""
    if not allowed_categories:
        return True
    primary = place.category.strip().lower()
    if primary in allowed_categories:
        return True
    for raw_tag in place.categories:
        tag = raw_tag.strip().lower()
        if tag in allowed_categories:
            return True
    return False


class RecommendationEngine:
    """Scores candidate places deterministically without fabricating missing data."""

    def __init__(self, weights: ExploreWeights | None = None) -> None:
        self._weights = weights or ExploreWeights()

    def score_explore_candidates(
        self,
        candidates: list[CanonicalPlace],
        preferences: UserPreferencesSchema,
        radius_meters: int,
        focus_category: str | None = None,
        context_preset: str | None = None,
        trip_purpose: str | None = None,
        local_hour: int | None = None,
        previously_shown_ids: set[str] | None = None,
        category_affinity: dict[str, float] | None = None,
    ) -> list[RecommendationItem]:
        """Score and explain every candidate place for Explore mode."""
        pref_cats = _normalize_preferred_categories(preferences.categories)
        focus_cat = focus_category.strip().lower() if focus_category else None
        preset_cats = set(
            CONTEXT_PRESET_CATEGORIES.get((context_preset or "").strip().lower(), [])
        )
        purpose_cats = set(
            TRIP_PURPOSE_CATEGORIES.get((trip_purpose or "").strip().lower(), [])
        )
        hour_cats = _time_context_categories(local_hour)
        shown = previously_shown_ids or set()
        affinity_map = category_affinity or {}
        w = self._weights
        max_radius = max(250.0, float(radius_meters))
        if focus_cat:
            allowed_cats = {focus_cat}
        elif purpose_cats:
            allowed_cats = purpose_cats
        elif preset_cats:
            allowed_cats = preset_cats
        else:
            allowed_cats = pref_cats

        eligible_candidates = _filter_by_dietary_and_budget(
            [
                p
                for p in candidates
                if _matches_allowed_categories(p, allowed_cats)
                and (p.distance_meters is None or p.distance_meters <= max_radius)
            ],
            preferences,
        )

        scored: list[RecommendationItem] = []
        for place in eligible_candidates:
            cat = place.category.strip().lower()
            reasons: list[str] = []

            # 1. Preference match
            if focus_cat and cat == focus_cat:
                pref_val = 1.0
                reasons.append(f"Matches your {cat.replace('_', ' ')} request")
            elif purpose_cats and cat in purpose_cats:
                pref_val = 1.0
                reasons.append(
                    f"Fits your {trip_purpose.replace('_', ' ')} trip purpose"
                    if trip_purpose
                    else "Matches trip purpose"
                )
            elif cat in pref_cats:
                pref_val = 1.0
                reasons.append(f"Matches your {cat.replace('_', ' ')} preference")
            else:
                pref_val = 0.25

            diet_bonus, diet_notes = _dietary_and_budget_bonus(place, preferences)
            reasons.extend(diet_notes)

            # 2. Straight-line distance decay
            if place.distance_meters is not None:
                dist_val = max(0.0, min(1.0, 1.0 - (place.distance_meters / max_radius)))
                dist_label = _format_distance_label(place.distance_meters)
                if dist_label and dist_val >= 0.45:
                    reasons.append(dist_label)
            else:
                dist_val = 0.5

            # 3. Quality (neutral 0.5 when open data lacks ratings)
            quality_val = bayesian_rating_score(place.rating, place.review_count)
            if place.rating is not None and place.rating >= 4.2:
                reasons.append(f"Rated {place.rating:.1f}/5")

            # 4. Opening hours (neutral 0.5 when unavailable)
            if place.open_now is True:
                opening_val = 1.0
                reasons.append("Open now")
            elif place.open_now is False:
                opening_val = 0.1
            else:
                opening_val = 0.5

            # 5. Time / preset context
            context_targets = preset_cats or hour_cats
            if context_targets and cat in context_targets:
                time_val = 1.0
                if preset_cats and context_preset:
                    reasons.append(
                        f"Good fit for {context_preset.replace('_', ' ')}"
                    )
                else:
                    reasons.append("Well-suited for this time of day")
            else:
                time_val = 0.5

            # 6. Novelty / repetition control
            novelty_val = 0.25 if place.place_id in shown else 1.0

            # 7. Adaptive feedback affinity (0.0 .. 1.0, neutral 0.5)
            raw_affinity = affinity_map.get(cat, 0.0)
            affinity_val = max(0.0, min(1.0, 0.5 + raw_affinity))
            if raw_affinity >= 0.15:
                reasons.append("Boosted by your saved/visited places")

            total = (
                w.preference * pref_val
                + w.distance * dist_val
                + w.quality * quality_val
                + w.opening * opening_val
                + w.time_context * time_val
                + w.novelty * novelty_val
                + w.feedback_affinity * affinity_val
                + diet_bonus
            )
            clamped_score = round(max(0.0, min(1.0, total)), 4)

            if not reasons:
                reasons.append("Nearby place matching your search radius")

            breakdown = [
                ScoreComponent(factor="preference", weight=w.preference, value=round(pref_val, 3)),
                ScoreComponent(factor="distance", weight=w.distance, value=round(dist_val, 3)),
                ScoreComponent(factor="quality", weight=w.quality, value=round(quality_val, 3)),
                ScoreComponent(factor="opening", weight=w.opening, value=round(opening_val, 3)),
                ScoreComponent(factor="time_context", weight=w.time_context, value=round(time_val, 3)),
                ScoreComponent(factor="novelty", weight=w.novelty, value=round(novelty_val, 3)),
                ScoreComponent(
                    factor="feedback_affinity",
                    weight=w.feedback_affinity,
                    value=round(affinity_val, 3),
                ),
            ]

            scored.append(
                RecommendationItem(
                    place=place,
                    score=clamped_score,
                    reasons=reasons[:3],
                    score_breakdown=breakdown,
                    distance_from_current_gps_m=place.distance_meters,
                )
            )

        return scored

    def score_route_candidates(
        self,
        candidates: list[CanonicalPlace],
        preferences: UserPreferencesSchema,
        max_detour_minutes: int,
        detours: dict[str, tuple[float, float]] | None = None,
        corridor_distances: dict[str, float] | None = None,
        along_route_distances: dict[str, float] | None = None,
        focus_category: str | None = None,
        trip_purpose: str | None = None,
        local_hour: int | None = None,
        previously_shown_ids: set[str] | None = None,
        category_affinity: dict[str, float] | None = None,
    ) -> list[RecommendationItem]:
        """Score route-corridor candidates using the same shared deterministic engine."""
        pref_cats = _normalize_preferred_categories(preferences.categories)
        focus_cat = focus_category.strip().lower() if focus_category else None
        purpose_cats = set(
            TRIP_PURPOSE_CATEGORIES.get((trip_purpose or "").strip().lower(), [])
        )
        hour_cats = _time_context_categories(local_hour)
        shown = previously_shown_ids or set()
        affinity_map = category_affinity or {}
        detour_map = detours or {}
        corridor_map = corridor_distances or {}
        along_route_map = along_route_distances or {}
        w = self._weights
        max_detour = max(1.0, float(max_detour_minutes))
        if focus_cat:
            allowed_cats = {focus_cat}
        elif purpose_cats:
            allowed_cats = purpose_cats
        else:
            allowed_cats = pref_cats

        max_radius = max(1.0, float(preferences.preferred_radius_meters))
        eligible_candidates = _filter_by_dietary_and_budget(
            [
                p
                for p in candidates
                if _matches_allowed_categories(p, allowed_cats)
                and (p.distance_meters is None or p.distance_meters <= max_radius)
            ],
            preferences,
        )

        scored: list[RecommendationItem] = []
        for place in eligible_candidates:
            cat = place.category.strip().lower()
            reasons: list[str] = []

            if focus_cat and cat == focus_cat:
                pref_val = 1.0
                reasons.append(f"Matches your {cat.replace('_', ' ')} request")
            elif purpose_cats and cat in purpose_cats:
                pref_val = 1.0
                reasons.append("Fits your trip purpose along the route")
            elif cat in pref_cats:
                pref_val = 1.0
                reasons.append(f"Matches your {cat.replace('_', ' ')} preference")
            else:
                pref_val = 0.25

            diet_bonus, diet_notes = _dietary_and_budget_bonus(place, preferences)
            reasons.extend(diet_notes)

            detour_min: float | None = None
            detour_m: float | None = None
            if place.place_id in detour_map:
                detour_min, detour_m = detour_map[place.place_id]
                detour_val = max(0.0, min(1.0, 1.0 - (detour_min / max_detour)))
                reasons.append(
                    f"+{detour_min:.0f} min, +{detour_m / 1000.0:.1f} km detour"
                )
            elif place.place_id in corridor_map:
                c_dist = corridor_map[place.place_id]
                detour_val = max(0.0, min(1.0, 1.0 - (c_dist / 3000.0)))
                reasons.append(f"~{int(round(c_dist))} m from your route")
            else:
                detour_val = 0.5

            # Prioritize proximity to user's live GPS within their preferred radius
            # while balancing upcoming-route detour convenience.
            if place.distance_meters is not None:
                user_prox = max(0.0, min(1.0, 1.0 - (place.distance_meters / max_radius)))
                route_convenience = (0.55 * user_prox) + (0.45 * detour_val)
            else:
                route_convenience = detour_val

            quality_val = bayesian_rating_score(place.rating, place.review_count)
            if place.rating is not None and place.rating >= 4.2:
                reasons.append(f"Rated {place.rating:.1f}/5")

            if place.open_now is True:
                opening_val = 1.0
                reasons.append("Open now")
            elif place.open_now is False:
                opening_val = 0.1
            else:
                opening_val = 0.5

            journey_val = 1.0 if (hour_cats and cat in hour_cats) else 0.55
            novelty_val = 0.25 if place.place_id in shown else 1.0
            raw_affinity = affinity_map.get(cat, 0.0)
            affinity_val = max(0.0, min(1.0, 0.5 + raw_affinity))

            total = (
                w.preference * pref_val
                + w.distance * route_convenience
                + w.quality * quality_val
                + w.opening * opening_val
                + w.time_context * journey_val
                + w.novelty * novelty_val
                + w.feedback_affinity * affinity_val
                + diet_bonus
            )
            clamped_score = round(max(0.0, min(1.0, total)), 4)
            if not reasons:
                reasons.append("Along your active route")

            breakdown = [
                ScoreComponent(factor="preference", weight=w.preference, value=round(pref_val, 3)),
                ScoreComponent(factor="detour", weight=w.distance, value=round(detour_val, 3)),
                ScoreComponent(factor="quality", weight=w.quality, value=round(quality_val, 3)),
                ScoreComponent(factor="opening", weight=w.opening, value=round(opening_val, 3)),
                ScoreComponent(factor="journey_context", weight=w.time_context, value=round(journey_val, 3)),
                ScoreComponent(factor="novelty", weight=w.novelty, value=round(novelty_val, 3)),
                ScoreComponent(factor="feedback_affinity", weight=w.feedback_affinity, value=round(affinity_val, 3)),
            ]

            scored.append(
                RecommendationItem(
                    place=place,
                    score=clamped_score,
                    reasons=reasons[:3],
                    score_breakdown=breakdown,
                    distance_from_current_gps_m=place.distance_meters,
                    distance_along_route_m=along_route_map.get(place.place_id),
                    detour_minutes=detour_min,
                    detour_distance_meters=detour_m,
                    detour_distance_m=detour_m,
                )
            )

        return scored

