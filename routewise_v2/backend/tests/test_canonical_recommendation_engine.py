"""Comprehensive tests verifying canonical ALG-1..ALG-5 recommendation & personalisation rules."""

from __future__ import annotations

from datetime import UTC, datetime, timedelta

import pytest

from app.providers.google_maps.models import NormalizedPlace, PlaceProvenance
from app.services.recommendations.engine import (
    CATEGORY_STRATEGIES,
    evaluate_recommendations,
)
from app.services.recommendations.models import (
    CandidateInput,
    InterestNodeScore,
    MovementState,
    ProfileStatus,
    SelectionOutcome,
    TravelMode,
    UserInterestProfileInput,
    UserPreferencesInput,
)
from app.services.recommendations.personalisation import (
    InterestEventInput,
    build_interest_profile,
)
from app.services.recommendations.taxonomy import (
    is_sensitive_trait,
    map_google_place_types,
    normalize_category_and_sub,
)


def _make_place(
    place_id: str,
    name: str,
    *,
    lat: float = 9.95,
    lng: float = 76.28,
    primary_type: str | None = "indian_restaurant",
    provider_types: list[str] | None = None,
    rating: float | None = 4.5,
    review_count: int | None = 180,
    price_level: int | None = 2,
    open_now: bool | None = True,
    business_status: str = "OPERATIONAL",
) -> NormalizedPlace:
    return NormalizedPlace(
        place_id=place_id,
        name=name,
        latitude=lat,
        longitude=lng,
        primary_type=primary_type,
        provider_types=provider_types or ([primary_type] if primary_type else []),
        business_status=business_status,
        rating=rating,
        review_count=review_count,
        price_level=price_level,
        open_now=open_now,
        provenance=PlaceProvenance(
            provider_place_id=place_id,
            field_mask_profile="PLACE_DETAILS_ENRICHED",
        ),
    )


def test_all_eight_category_strategies_sum_to_exact_one() -> None:
    assert len(CATEGORY_STRATEGIES) == 8
    for name, w in CATEGORY_STRATEGIES.items():
        total = w.w_p + w.w_r + w.w_q + w.w_o + w.w_c + w.w_n
        assert total == pytest.approx(1.0, abs=1e-9), f"{name} summed to {total}"
    assert CATEGORY_STRATEGIES["fuel_station"].alpha_max == 0.0


def test_taxonomy_aliases_unmapped_and_sensitive_trait_denylist() -> None:
    assert normalize_category_and_sub("adventure", "waterfalls") == ("nature", "waterfalls")
    assert map_google_place_types("unknown_obscure_type", []) == ("unmapped", None)
    assert is_sensitive_trait("religion") is True
    assert is_sensitive_trait("political") is True
    assert is_sensitive_trait("food") is False


def test_alg1_personalisation_off_disables_both_alpha_and_negative_penalty() -> None:
    cand = CandidateInput(
        place=_make_place("p1", "Spice Garden", primary_type="indian_restaurant"),
        gps_distance_meters=600.0,
    )
    profile = UserInterestProfileInput(
        status=ProfileStatus.OK,
        profile_confidence=0.95,
        nodes=[
            InterestNodeScore(
                category="food",
                subcategory="indian",
                score=0.9,
                confidence=0.9,
                sources=["manual_interest"],
            )
        ],
        category_negative_penalties={"food": 0.8},
    )

    decision_off = evaluate_recommendations(
        candidates=[cand],
        mode=TravelMode.EXPLORE,
        preferences=UserPreferencesInput(
            preferred_categories=["food"],
            personalisation_enabled=False,
        ),
        interest_profile=profile,
    )
    assert decision_off.profile_status == ProfileStatus.DISABLED
    assert decision_off.fallback_used is False
    rec = decision_off.recommendations[0]
    assert rec.breakdown.alpha == 0.0
    assert rec.breakdown.beta_eff == 0.0
    assert rec.breakdown.final_score == rec.breakdown.base_score


def test_stage3_hard_filters_block_ineligible_places_even_with_high_interest() -> None:
    cands = [
        # Exceeds max detour -> MUST be rejected even with huge interest
        CandidateInput(
            place=_make_place("p_far", "Dream Waterfall", primary_type="waterfall"),
            corridor_distance_meters=500.0,
            along_route_meters=2000.0,
            detour_duration_seconds=22 * 60,
            detour_distance_meters=3000,
        ),
        # Closed -> MUST be rejected
        CandidateInput(
            place=_make_place("p_closed", "Closed Cafe", primary_type="cafe", open_now=False),
            corridor_distance_meters=200.0,
            along_route_meters=1500.0,
            detour_duration_seconds=120,
            detour_distance_meters=400,
        ),
        # Strict vegetarian violation -> MUST be rejected
        CandidateInput(
            place=_make_place(
                "p_steak",
                "Prime Steakhouse",
                primary_type="steak_house",
                provider_types=["steak_house", "restaurant"],
            ),
            corridor_distance_meters=100.0,
            along_route_meters=1200.0,
            detour_duration_seconds=120,
            detour_distance_meters=300,
        ),
        # Valid eligible stop
        CandidateInput(
            place=_make_place(
                "p_ok",
                "Green Leaf Veg",
                primary_type="vegetarian_restaurant",
                provider_types=["vegetarian_restaurant", "restaurant"],
            ),
            corridor_distance_meters=300.0,
            along_route_meters=1800.0,
            detour_duration_seconds=180,
            detour_distance_meters=600,
        ),
    ]
    decision = evaluate_recommendations(
        candidates=cands,
        mode=TravelMode.DESTINATION_ACTIVE,
        movement_state=MovementState.MOVING,
        preferences=UserPreferencesInput(
            preferred_categories=["nature", "food", "cafes"],
            dietary_restrictions=["vegetarian"],
            strict_dietary=True,
            max_detour_minutes=15,
        ),
        interest_profile=UserInterestProfileInput(
            status=ProfileStatus.OK,
            profile_confidence=0.95,
            nodes=[
                InterestNodeScore(
                    category="nature",
                    subcategory="waterfalls",
                    score=1.0,
                    confidence=1.0,
                    sources=["manual_interest"],
                )
            ],
        ),
    )
    assert [r.place.place_id for r in decision.recommendations] == ["p_ok"]
    reasons = {r.place_id: r.reason for r in decision.rejected}
    assert reasons["p_far"] == "EXCEEDS_MAX_DETOUR"
    assert reasons["p_closed"] == "CLOSED_AT_ETA"
    assert reasons["p_steak"] == "STRICT_DIET_VIOLATION"


def test_alg2_alg3_alg4_alg5_unknown_quality_unmapped_fuel_and_single_candidate() -> None:
    # 1) Unmapped named POI with unknown rating stays eligible with Q = 0.50
    unmapped = CandidateInput(
        place=_make_place(
            "p_unmapped",
            "Historic Ferry Pier",
            primary_type="ferry_terminal",
            rating=None,
            review_count=None,
            open_now=None,
        ),
        gps_distance_meters=400.0,
    )
    res_single = evaluate_recommendations(
        candidates=[unmapped],
        mode=TravelMode.EXPLORE,
        preferences=UserPreferencesInput(),
        interest_profile=UserInterestProfileInput(status=ProfileStatus.EMPTY),
    )
    assert len(res_single.recommendations) == 1
    rec = res_single.recommendations[0]
    assert rec.unmapped is True
    assert rec.breakdown.quality_score == pytest.approx(0.50)
    assert "rating" in rec.breakdown.unknown_fields
    assert res_single.top_probability is not None and res_single.top_probability <= 1.0
    assert "ahead on your route" not in rec.explanation.lower()

    # 2) Fuel station ignores personalisation (alpha == 0.0)
    fuel = CandidateInput(
        place=_make_place("p_fuel", "Highway Fuel", primary_type="gas_station"),
        corridor_distance_meters=100.0,
        along_route_meters=900.0,
        detour_duration_seconds=60,
        detour_distance_meters=200,
    )
    res_fuel = evaluate_recommendations(
        candidates=[fuel],
        mode=TravelMode.DESTINATION_ACTIVE,
        preferences=UserPreferencesInput(preferred_categories=["fuel"]),
        interest_profile=UserInterestProfileInput(
            status=ProfileStatus.OK,
            profile_confidence=1.0,
            nodes=[
                InterestNodeScore(
                    category="fuel",
                    subcategory="gas_station",
                    score=1.0,
                    confidence=1.0,
                    sources=["manual_interest"],
                )
            ],
        ),
    )
    assert res_fuel.recommendations[0].breakdown.alpha == 0.0

    # 3) Destination mode without exact detour stays LIST_ONLY (never announced)
    no_detour = CandidateInput(
        place=_make_place("p_nodet", "Unverified Stop", primary_type="cafe"),
        corridor_distance_meters=200.0,
        along_route_meters=1200.0,
        detour_duration_seconds=None,
        detour_distance_meters=None,
    )
    res_nodet = evaluate_recommendations(
        candidates=[no_detour],
        mode=TravelMode.DESTINATION_ACTIVE,
        preferences=UserPreferencesInput(preferred_categories=["cafes"]),
        interest_profile=UserInterestProfileInput(status=ProfileStatus.EMPTY),
    )
    assert res_nodet.outcome == SelectionOutcome.LIST_ONLY
    assert res_nodet.best_recommendation is not None
    assert res_nodet.best_recommendation.eligible_for_announcement is False

    # 4) ALG-4: DESTINATION_PREVIEW keeps m_ahead = -50 m even if GPS reports moving
    near_origin = CandidateInput(
        place=_make_place("p_preview_near", "Origin Coffee", primary_type="cafe"),
        corridor_distance_meters=40.0,
        along_route_meters=-20.0,
        detour_duration_seconds=60,
        detour_distance_meters=150,
    )
    res_preview = evaluate_recommendations(
        candidates=[near_origin],
        mode=TravelMode.DESTINATION_PREVIEW,
        movement_state=MovementState.MOVING,
        preferences=UserPreferencesInput(preferred_categories=["cafes"]),
        interest_profile=UserInterestProfileInput(status=ProfileStatus.EMPTY),
    )
    assert [r.place.place_id for r in res_preview.recommendations] == ["p_preview_near"]


def test_personalisation_noisy_or_decay_dedupe_single_skip_and_sensitive_filter() -> None:
    now = datetime(2026, 12, 25, 12, 0, tzinfo=UTC)
    events = [
        InterestEventInput(
            event_type="explicit_interest",
            source="manual_interest",
            category="adventure",
            subcategory="waterfalls",
            occurred_at=now - timedelta(days=90),
            is_manual_explicit=True,
        ),
        # Duplicate events on same day must be deduplicated
        InterestEventInput(
            event_type="saved",
            source="routewise_saved_place",
            category="cafes",
            subcategory="coffee",
            occurred_at=now - timedelta(days=1),
            dedupe_key="save:cafe_1",
        ),
        InterestEventInput(
            event_type="saved",
            source="routewise_saved_place",
            category="cafes",
            subcategory="coffee",
            occurred_at=now - timedelta(days=1),
            dedupe_key="save:cafe_1",
        ),
        # Single skip must NEVER create a negative penalty
        InterestEventInput(
            event_type="skipped",
            source="routewise_feedback",
            category="shopping",
            subcategory=None,
            occurred_at=now - timedelta(hours=2),
        ),
        # Sensitive trait must be ignored completely (Rule R15)
        InterestEventInput(
            event_type="explicit_interest",
            source="manual_interest",
            category="religion",
            subcategory=None,
            occurred_at=now,
            is_manual_explicit=True,
        ),
    ]
    profile = build_interest_profile(events=events, personalisation_enabled=True, now=now)
    assert profile.status == ProfileStatus.OK
    cats = {(n.category, n.subcategory) for n in profile.nodes}
    assert ("nature", "waterfalls") in cats
    assert ("cafes", "coffee") in cats
    assert all(n.category != "religion" for n in profile.nodes)
    assert "shopping" not in profile.category_negative_penalties
