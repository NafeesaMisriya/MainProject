"""Regression tests for strict GPS preferred-radius enforcement, corridor bounds, passed-place exclusion, and category fallback."""

import pytest
from app.core.budget import RequestBudgetGuard
from app.core.cache import TTLCache
from app.core.config import Settings
from app.schemas.common import GeoPoint
from app.schemas.place import CanonicalPlace
from app.schemas.preferences import DEFAULT_CATEGORIES, UserPreferencesSchema
from app.services.providers.base import PlacesProvider
from app.services.providers.local_fixture_provider import (
    LocalFixtureGeocodingProvider,
    LocalFixtureRoutingProvider,
)
from app.services.providers.registry import ProviderRegistry
from app.services.recommendation_engine import (
    RecommendationEngine,
    _normalize_preferred_categories,
)
from app.services.route_service import (
    RouteDiscoveryService,
    is_place_ahead_on_route,
    project_point_onto_polyline,
    slice_lookahead_route,
)


def _place(
    pid: str,
    name: str,
    category: str,
    distance_m: float = 500.0,
    lat: float = 10.06,
    lng: float = 76.62,
    categories: list[str] | None = None,
) -> CanonicalPlace:
    return CanonicalPlace(
        place_id=pid,
        provider="local_fixture",
        name=name,
        category=category,
        categories=categories or [category],
        location=GeoPoint(latitude=lat, longitude=lng),
        distance_meters=distance_m,
        attribution="Synthetic",
    )


class _StubPlacesProvider(PlacesProvider):
    """Returns a fixed set of places to isolate RouteDiscoveryService filtering logic."""

    name = "stub_places"
    attribution = "Stub"

    def __init__(self, places: list[CanonicalPlace]) -> None:
        self._places = places
        self.observed_radii: list[int] = []

    async def search_nearby(
        self,
        center: GeoPoint,
        radius_meters: int,
        categories: list[str],
        limit: int = 20,
    ) -> list[CanonicalPlace]:
        self.observed_radii.append(radius_meters)
        return list(self._places)

    async def get_place_details(self, place_id: str) -> CanonicalPlace | None:
        return next((p for p in self._places if p.place_id == place_id), None)


def _make_route_service(places: list[CanonicalPlace]) -> tuple[RouteDiscoveryService, _StubPlacesProvider]:
    settings = Settings(
        app_env="development",
        debug=True,
        database_url="sqlite+aiosqlite:///:memory:",
        places_provider="local_fixture",
        routing_provider="local_fixture",
        geocoding_provider="local_fixture",
    )
    stub = _StubPlacesProvider(places)
    registry = ProviderRegistry(
        places=stub,
        routing=LocalFixtureRoutingProvider(),
        geocoding=LocalFixtureGeocodingProvider(),
        places_dev_fallback=None,
    )
    service = RouteDiscoveryService(
        registry=registry,
        cache=TTLCache(ttl_seconds=60, max_entries=100),
        budget=RequestBudgetGuard(settings=settings),
    )
    return service, stub


def test_explore_engine_strictly_enforces_saved_interests_and_radius() -> None:
    engine = RecommendationEngine()
    prefs = UserPreferencesSchema(
        categories=["cafe"],
        preferred_radius_meters=1500,
    )
    candidates = [
        _place("p1", "Close Cafe", "cafe", 600.0),
        _place("p2", "Far Cafe", "cafe", 2400.0),
        _place("p3", "Unwanted Fuel", "fuel", 400.0),
    ]

    scored = engine.score_explore_candidates(
        candidates=candidates,
        preferences=prefs,
        radius_meters=1500,
    )
    ids = [item.place.place_id for item in scored]
    assert ids == ["p1"]


def test_route_engine_strictly_enforces_saved_interests_without_manual_category() -> None:
    engine = RecommendationEngine()
    prefs = UserPreferencesSchema(
        categories=["restaurant", "tourist_attraction"],
        preferred_radius_meters=2000,
    )
    candidates = [
        _place("r1", "Spice Kitchen", "restaurant", 1100.0),
        _place("r2", "Highway Petrol", "fuel", 900.0),
        _place("r3", "Hill Viewpoint", "tourist_attraction", 1800.0),
        _place("r4", "Random Shop", "other", 500.0),
    ]

    scored = engine.score_route_candidates(
        candidates=candidates,
        preferences=prefs,
        max_detour_minutes=15,
        corridor_distances={"r1": 200.0, "r2": 100.0, "r3": 400.0, "r4": 50.0},
    )
    ids = {item.place.place_id for item in scored}
    assert ids == {"r1", "r3"}


def test_empty_null_and_whitespace_categories_fallback_to_defaults() -> None:
    engine = RecommendationEngine()
    assert _normalize_preferred_categories([]) == set(DEFAULT_CATEGORIES)
    assert _normalize_preferred_categories(None) == set(DEFAULT_CATEGORIES)
    assert _normalize_preferred_categories(["", "   ", "\t"]) == set(DEFAULT_CATEGORIES)
    assert _normalize_preferred_categories(["  Cafe ", ""]) == {"cafe"}

    candidates = [
        _place("c_cafe", "Default Cafe", "cafe", 300.0),
        _place("c_other", "Unlisted Hardware", "hardware", 200.0),
    ]

    for raw_cats in ([], ["   ", ""]):
        prefs = UserPreferencesSchema(categories=raw_cats, preferred_radius_meters=2000)
        explore_ids = [
            i.place.place_id
            for i in engine.score_explore_candidates(
                candidates=candidates, preferences=prefs, radius_meters=2000
            )
        ]
        route_ids = [
            i.place.place_id
            for i in engine.score_route_candidates(
                candidates=candidates, preferences=prefs, max_detour_minutes=15
            )
        ]
        assert explore_ids == ["c_cafe"]
        assert route_ids == ["c_cafe"]

    # Null categories via model_construct also falls back cleanly to DEFAULT_CATEGORIES
    null_prefs = UserPreferencesSchema.model_construct(
        categories=None,
        preferred_radius_meters=2000,
    )
    null_route_ids = [
        i.place.place_id
        for i in engine.score_route_candidates(
            candidates=candidates, preferences=null_prefs, max_detour_minutes=15
        )
    ]
    assert null_route_ids == ["c_cafe"]


@pytest.mark.asyncio
async def test_route_discovery_strictly_enforces_small_preferred_radius_and_excludes_passed() -> None:
    # Straight east-west route at lat=10.06 (~109.5 m per 0.001 deg lng).
    # User is at lng=76.620 (vertex 2); vertices 0..1 are behind the user; 3..10 are ahead.
    full_route = [
        GeoPoint(latitude=10.06, longitude=76.600 + (i * 0.010)) for i in range(11)
    ]
    origin = GeoPoint(latitude=10.06, longitude=76.620)
    destination = full_route[-1]

    # Small preferred radius: 400 m (must NOT be silently clamped to 500 m or expanded to 5 km)
    within_ahead = _place(
        "p_in",
        "Ahead Cafe 300m",
        "cafe",
        lat=10.060,
        lng=76.6227,  # ~296 m east (ahead)
    )
    outside_ahead = _place(
        "p_out",
        "Ahead Cafe 1500m",
        "cafe",
        lat=10.060,
        lng=76.6340,  # ~1530 m east (ahead, but > 400 m preferred radius!)
    )
    passed_behind = _place(
        "p_passed",
        "Behind Cafe 300m",
        "cafe",
        lat=10.060,
        lng=76.6170,  # ~328 m west (behind user on route, > 150 m behind tolerance!)
    )

    service, stub = _make_route_service([within_ahead, outside_ahead, passed_behind])
    res = await service.discover_along_route(
        origin=origin,
        destination=destination,
        categories=["cafe"],
        user_key="u-radius",
        route_geometry=full_route,
        route_id="r-test",
        exclude_passed=True,
        corridor_radius_meters=400,
    )

    returned_ids = [p.place_id for p in res.places]
    assert returned_ids == ["p_in"]
    assert all(r == 400 for r in stub.observed_radii)


@pytest.mark.asyncio
async def test_route_discovery_enforces_lateral_corridor_cap_at_2000m() -> None:
    # User sets a 4000 m preferred radius; lateral corridor must remain capped at 2000 m.
    full_route = [
        GeoPoint(latitude=10.06, longitude=76.620 + (i * 0.010)) for i in range(6)
    ]
    origin = full_route[0]
    destination = full_route[-1]

    # Place 1: ~1100 m ahead, ~500 m north of route -> within 4000 m GPS radius AND <= 2000 m corridor
    inside_corridor = _place(
        "p_ok",
        "On-Corridor Cafe",
        "cafe",
        lat=10.0645,
        lng=76.630,
    )
    # Place 2: ~1100 m east, ~2500 m north of route -> ~2730 m from GPS (<= 4000 m),
    # BUT ~2500 m off the route (> 2000 m lateral corridor cap!) -> MUST be excluded!
    outside_corridor = _place(
        "p_off_corridor",
        "Too Far Off Route Cafe",
        "cafe",
        lat=10.0825,
        lng=76.630,
    )

    service, stub = _make_route_service([inside_corridor, outside_corridor])
    res = await service.discover_along_route(
        origin=origin,
        destination=destination,
        categories=["cafe"],
        user_key="u-corridor",
        route_geometry=full_route,
        route_id="r-corridor",
        exclude_passed=True,
        corridor_radius_meters=4000,
    )

    returned_ids = [p.place_id for p in res.places]
    assert returned_ids == ["p_ok"]
    # Origin (index 0) uses full preferred_radius_meters (4000) for starting-area parity;
    # subsequent corridor samples cap at 2000 m.
    assert stub.observed_radii[0] == 4000
    assert all(r == 2000 for r in stub.observed_radii[1:])


def test_slice_lookahead_route_caps_sampling_to_upcoming_segment() -> None:
    # ~55 km east-west polyline (0.05 deg lng ~ 5.5 km near equator)
    polyline = [
        GeoPoint(latitude=10.06, longitude=76.60 + (i * 0.05)) for i in range(11)
    ]
    window = slice_lookahead_route(polyline, max_lookahead_meters=10000.0)
    assert len(window) < len(polyline)
    assert window[0] == polyline[0]
    assert window[-1].longitude < polyline[-1].longitude


@pytest.mark.asyncio
async def test_chainage_excludes_passed_and_keeps_upcoming_on_sparse_straight_segment() -> None:
    # Ultra-sparse 2-vertex straight highway segment (~11 km long, NO intermediate vertices!)
    sparse_route = [
        GeoPoint(latitude=10.06, longitude=76.600),
        GeoPoint(latitude=10.06, longitude=76.700),
    ]
    # Live GPS is ~5.5 km into the segment
    live_gps = GeoPoint(latitude=10.06, longitude=76.650)
    destination = sparse_route[-1]

    # Recently passed: ~300 m behind live GPS on the SAME sparse segment
    recently_passed = _place(
        "p_sparse_passed",
        "Passed Highway Tea",
        "cafe",
        lat=10.060,
        lng=76.6472,  # ~307 m west (behind)
    )
    # Within GPS tolerance (~80 m behind live GPS, < 150 m tolerance -> kept!)
    within_gps_tolerance = _place(
        "p_gps_tol",
        "Right Beside Me Cafe",
        "cafe",
        lat=10.060,
        lng=76.6493,  # ~77 m west (within 150 m tolerance)
    )
    # Upcoming: ~450 m ahead on the SAME sparse segment
    upcoming = _place(
        "p_sparse_ahead",
        "Upcoming Highway Cafe",
        "cafe",
        lat=10.060,
        lng=76.6541,  # ~449 m east (ahead)
    )
    # Genuinely off-route: ~450 m east, ~2400 m north (> 2000 m lateral corridor)
    off_route = _place(
        "p_sparse_off_route",
        "Far North Cafe",
        "cafe",
        lat=10.0816,
        lng=76.6541,
    )

    service, _ = _make_route_service(
        [recently_passed, within_gps_tolerance, upcoming, off_route]
    )
    res = await service.discover_along_route(
        origin=live_gps,
        destination=destination,
        categories=["cafe"],
        user_key="u-sparse",
        route_geometry=sparse_route,
        route_id="r-sparse",
        exclude_passed=True,
        corridor_radius_meters=3000,
    )

    returned_ids = {p.place_id for p in res.places}
    assert returned_ids == {"p_gps_tol", "p_sparse_ahead"}


def test_chainage_handles_curved_route_and_gps_tolerance_boundaries() -> None:
    # 90-degree curved L-shaped route: east 2.2 km then north 2.2 km
    curved_route = [
        GeoPoint(latitude=10.060, longitude=76.600),
        GeoPoint(latitude=10.060, longitude=76.620),
        GeoPoint(latitude=10.080, longitude=76.620),
    ]
    # Live GPS has rounded the corner and is ~550 m north on leg 2
    live_gps = GeoPoint(latitude=10.065, longitude=76.620)
    user_progress, lateral, seg_idx = project_point_onto_polyline(live_gps, curved_route)
    assert seg_idx == 1
    assert lateral < 5.0
    assert user_progress > 2500.0

    # Place back on leg 1 (already passed before the corner)
    passed_leg1 = GeoPoint(latitude=10.060, longitude=76.615)
    # Place ~100 m behind on leg 2 (within 150 m GPS tolerance)
    near_behind_leg2 = GeoPoint(latitude=10.0641, longitude=76.620)
    # Place ~250 m behind on leg 2 (beyond 150 m GPS tolerance)
    far_behind_leg2 = GeoPoint(latitude=10.0627, longitude=76.620)
    # Place ~400 m ahead on leg 2
    ahead_leg2 = GeoPoint(latitude=10.0686, longitude=76.620)

    assert is_place_ahead_on_route(
        passed_leg1, curved_route, user_location=live_gps
    ) is False
    assert is_place_ahead_on_route(
        near_behind_leg2, curved_route, user_location=live_gps
    ) is True
    assert is_place_ahead_on_route(
        far_behind_leg2, curved_route, user_location=live_gps
    ) is False
    assert is_place_ahead_on_route(
        ahead_leg2, curved_route, user_location=live_gps
    ) is True


def test_dietary_and_budget_are_enforced_as_eligibility_filters() -> None:
    engine = RecommendationEngine()

    veg_budget_prefs = UserPreferencesSchema(
        categories=["restaurant", "fuel"],
        preferred_radius_meters=3000,
        price_preference="budget",
        dietary_preferences=["vegetarian"],
    )

    veg_cheap = _place("r_veg_cheap", "Pure Veg Tiffin", "restaurant", 400.0).model_copy(
        update={"price_level": 1}
    )
    veg_expensive = _place(
        "r_veg_exp", "Pure Veg Luxury Dining", "restaurant", 300.0
    ).model_copy(update={"price_level": 3})
    non_veg_cheap = _place(
        "r_steak", "Highway Steakhouse & BBQ", "restaurant", 250.0
    ).model_copy(update={"price_level": 1})
    fuel_station = _place("f_1", "IndianOil Fuel", "fuel", 350.0)

    scored = engine.score_explore_candidates(
        candidates=[veg_cheap, veg_expensive, non_veg_cheap, fuel_station],
        preferences=veg_budget_prefs,
        radius_meters=3000,
    )
    ids = {item.place.place_id for item in scored}
    # Expensive veg rejected by budget, steakhouse rejected by vegetarian, fuel unaffected
    assert ids == {"r_veg_cheap", "f_1"}


@pytest.mark.asyncio
async def test_different_user_radii_and_starting_gps_focus_exclude_distant_destination_places() -> None:
    # 10 km straight route east from Kothamangalam
    route = [
        GeoPoint(latitude=10.06, longitude=76.600 + (i * 0.010)) for i in range(10)
    ]
    start_gps = route[0]
    destination = route[-1]

    near_start = _place("p_start", "Start Corner Cafe", "cafe", lat=10.060, lng=76.603)  # ~330 m
    mid_route = _place("p_mid", "Midway Cafe", "cafe", lat=10.060, lng=76.625)  # ~2.7 km
    near_dest = _place("p_dest", "Destination Cafe", "cafe", lat=10.060, lng=76.688)  # ~9.6 km

    # User A configured 1500 m radius -> only near_start is eligible
    service_a, _ = _make_route_service([near_start, mid_route, near_dest])
    res_a = await service_a.discover_along_route(
        origin=start_gps,
        destination=destination,
        categories=["cafe"],
        user_key="user-a",
        route_geometry=route,
        route_id="r1",
        exclude_passed=True,
        corridor_radius_meters=1500,
    )
    assert [p.place_id for p in res_a.places] == ["p_start"]

    # User B configured 4000 m radius -> near_start and mid_route eligible, near_dest still excluded
    service_b, _ = _make_route_service([near_start, mid_route, near_dest])
    res_b = await service_b.discover_along_route(
        origin=start_gps,
        destination=destination,
        categories=["cafe"],
        user_key="user-b",
        route_geometry=route,
        route_id="r1",
        exclude_passed=True,
        corridor_radius_meters=4000,
    )
    assert {p.place_id for p in res_b.places} == {"p_start", "p_mid"}


@pytest.mark.asyncio
async def test_explore_and_destination_parity_and_distinct_distance_fields() -> None:
    # 16 km east-west route; user's preferred radius is 5000 m
    route = [
        GeoPoint(latitude=10.06, longitude=76.600 + (i * 0.015)) for i in range(11)
    ]
    live_gps = route[0]
    destination = route[-1]

    nearby_cafe = _place(
        "cafe_3km", "Highway Roast Cafe", "cafe", lat=10.060, lng=76.628  # ~3.07 km ahead
    )
    distant_dest_cafe = _place(
        "cafe_15km", "Far Destination Cafe", "cafe", lat=10.060, lng=76.740  # ~15.3 km ahead
    )

    prefs = UserPreferencesSchema(categories=["cafe"], preferred_radius_meters=5000)
    service, stub = _make_route_service([nearby_cafe, distant_dest_cafe])
    corridor = await service.discover_along_route(
        origin=live_gps,
        destination=destination,
        categories=["cafe"],
        user_key="u-parity",
        route_geometry=route,
        route_id="r-parity",
        exclude_passed=True,
        corridor_radius_meters=5000,
    )
    # Starting-area discovery queried full 5000 m radius so 3 km cafe was retrieved!
    assert stub.observed_radii[0] == 5000
    assert [p.place_id for p in corridor.places] == ["cafe_3km"]

    engine = RecommendationEngine()
    route_items = engine.score_route_candidates(
        candidates=corridor.places,
        preferences=prefs,
        max_detour_minutes=15,
        corridor_distances=corridor.corridor_distances,
        along_route_distances=corridor.along_route_distances,
    )
    assert len(route_items) == 1
    item = route_items[0]
    assert item.distance_from_current_gps_m is not None
    assert item.distance_from_current_gps_m <= 5000.0
    assert item.distance_along_route_m is not None
    assert item.distance_along_route_m >= 0.0

    # Same nearby cafe is also returned in Explore mode with matching GPS distance
    explore_items = engine.score_explore_candidates(
        candidates=corridor.places,
        preferences=prefs,
        radius_meters=5000,
    )
    assert [i.place.place_id for i in explore_items] == ["cafe_3km"]
    assert explore_items[0].distance_from_current_gps_m == item.distance_from_current_gps_m


def test_geoapify_normalizer_extracts_real_metadata_without_fabricating_missing_fields() -> None:
    from app.services.providers.geoapify_places import GeoapifyPlacesProvider

    provider = GeoapifyPlacesProvider(api_key="dummy")
    feature = {
        "geometry": {"coordinates": [76.621, 10.061]},
        "properties": {
            "place_id": "geo-1",
            "name": "Kerala Spice House",
            "categories": ["catering.restaurant"],
            "formatted": "NH 85, Kothamangalam",
            "catering": {
                "cuisine": "south_indian;kerala",
                "diet": {"vegetarian": True},
            },
            "facilities": {
                "internet_access": True,
                "outdoor_seating": True,
            },
            "opening_hours": "Mo-Su 07:00-22:00",
        },
    }
    place = provider._normalize_feature(
        feature, center=GeoPoint(latitude=10.06, longitude=76.62), requested=["restaurant"]
    )
    assert place is not None
    assert place.cuisine_specialities == ["South Indian", "Kerala"]
    assert place.dietary_tags == ["vegetarian"]
    assert "Wi-Fi available" in place.highlights
    assert "Outdoor seating" in place.highlights
    assert place.opening_hours_text == "Mo-Su 07:00-22:00"
    # Never fabricates unavailable ratings, prices, or popular dishes
    assert place.rating is None
    assert place.price_level is None
    assert place.popular_dishes == []
