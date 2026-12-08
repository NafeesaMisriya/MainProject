"""Unit tests for deterministic Explore scoring, Bayesian rating, diversity, and dedupe."""

from app.schemas.common import GeoPoint
from app.schemas.place import CanonicalPlace
from app.schemas.preferences import UserPreferencesSchema
from app.services.discovery_service import deduplicate_places, encode_geohash
from app.services.ranking_service import RankingService
from app.services.recommendation_engine import (
    RecommendationEngine,
    bayesian_rating_score,
)


def _make_place(
    place_id: str,
    name: str,
    category: str,
    distance_meters: float,
    rating: float | None = None,
    review_count: int | None = None,
    open_now: bool | None = None,
    lat: float = 10.0,
    lng: float = 76.0,
) -> CanonicalPlace:
    return CanonicalPlace(
        place_id=place_id,
        provider="test_provider",
        name=name,
        category=category,
        categories=[category],
        location=GeoPoint(latitude=lat, longitude=lng),
        distance_meters=distance_meters,
        rating=rating,
        review_count=review_count,
        open_now=open_now,
        attribution="Test Attribution",
    )


def test_bayesian_rating_prevents_small_sample_5_star_beating_established_4_6() -> None:
    few_reviews = bayesian_rating_score(rating=5.0, review_count=3)
    many_reviews = bayesian_rating_score(rating=4.6, review_count=800)
    assert many_reviews > few_reviews
    assert bayesian_rating_score(rating=None, review_count=None) == 0.5


def test_open_data_missing_rating_and_hours_scores_neutrally_without_fabrication() -> None:
    engine = RecommendationEngine()
    prefs = UserPreferencesSchema(categories=["cafe"])
    p_near = _make_place("p1", "Town Cafe", "cafe", distance_meters=300.0)
    p_far = _make_place("p2", "Far Cafe", "cafe", distance_meters=2500.0)

    scored = engine.score_explore_candidates(
        candidates=[p_far, p_near],
        preferences=prefs,
        radius_meters=3000,
    )
    ranked = RankingService().rank(scored)
    assert ranked[0].place.place_id == "p1"
    assert ranked[0].place.rating is None
    assert ranked[0].place.opening_hours_text is None
    # Never fabricate rating or open-now claims in reasons
    joined = " ".join(ranked[0].reasons).lower()
    assert "rated" not in joined
    assert "open now" not in joined
    assert "straight-line" in joined


def test_feedback_affinity_and_novelty_influence_ranking() -> None:
    engine = RecommendationEngine()
    prefs = UserPreferencesSchema(categories=["cafe", "scenic"])
    cafe = _make_place("c1", "Cafe One", "cafe", distance_meters=500.0)
    scenic = _make_place("s1", "Scenic Point", "scenic", distance_meters=500.0)

    boosted = engine.score_explore_candidates(
        candidates=[cafe, scenic],
        preferences=prefs,
        radius_meters=3000,
        category_affinity={"scenic": 0.35},
    )
    ranked = RankingService().rank(boosted)
    assert ranked[0].place.place_id == "s1"

    # Marking s1 as previously shown lowers its novelty score
    repeated = engine.score_explore_candidates(
        candidates=[cafe, scenic],
        preferences=prefs,
        radius_meters=3000,
        previously_shown_ids={"s1"},
    )
    ranked_repeat = RankingService().rank(repeated)
    assert ranked_repeat[0].place.place_id == "c1"


def test_ranking_suppresses_dismissed_and_enforces_category_diversity() -> None:
    engine = RecommendationEngine()
    prefs = UserPreferencesSchema(categories=["cafe", "fuel"])
    candidates = [
        _make_place(f"cafe-{i}", f"Cafe {i}", "cafe", distance_meters=200.0 + i * 50)
        for i in range(5)
    ] + [_make_place("fuel-1", "Highway Fuel", "fuel", distance_meters=900.0)]

    scored = engine.score_explore_candidates(
        candidates=candidates,
        preferences=prefs,
        radius_meters=3000,
    )
    ranked = RankingService().rank(
        scored,
        dismissed_place_ids={"cafe-0"},
        limit=5,
        enforce_diversity=True,
        max_per_category_in_top=3,
    )
    ids = [r.place.place_id for r in ranked]
    assert "cafe-0" not in ids
    # Fuel should appear within top 4 because cafe is capped at 3 in the primary band
    assert "fuel-1" in ids[:4]


def test_geohash_and_deduplication() -> None:
    gh1 = encode_geohash(10.0600, 76.6200, precision=6)
    gh2 = encode_geohash(10.0601, 76.6201, precision=6)
    assert len(gh1) == 6
    assert gh1 == gh2

    dup_a = _make_place("id-1", "Roadside Cafe", "cafe", 200.0, lat=10.06001, lng=76.62001)
    dup_b = _make_place("id-2", "roadside cafe ", "cafe", 205.0, lat=10.06002, lng=76.62002)
    unique = deduplicate_places([dup_a, dup_b])
    assert len(unique) == 1

