"""Controlled 2-level RouteWise interest taxonomy & Google Places API (New) type mapping."""

from __future__ import annotations

from collections.abc import Sequence

# Controlled 2-level taxonomy (canonical category -> subcategories)
TAXONOMY: dict[str, tuple[str, ...]] = {
    "food": ("kerala_cuisine", "indian", "vegetarian", "seafood", "bakery_snacks", "fast_food"),
    "cafes": ("coffee", "bakery", "desserts", "tea_house"),
    "travel": ("tourist_attractions", "heritage", "museums", "sightseeing"),
    "nature": ("waterfalls", "parks", "gardens", "scenic_viewpoints", "beaches", "trekking"),
    "shopping": ("malls", "markets", "local_shopping"),
    "entertainment": ("cinema", "amusement", "recreation"),
    "fuel": ("gas_station", "ev_charging"),
    "rest_stop": ("rest_area", "lodging", "pharmacy", "hospital"),
    "lifestyle": ("resorts", "wellness", "leisure"),
}

# Alias normalization (e.g. adventure/waterfalls -> canonical nature/waterfalls)
SUBCATEGORY_ALIASES: dict[tuple[str, str], tuple[str, str]] = {
    ("adventure", "waterfalls"): ("nature", "waterfalls"),
    ("adventure", "trekking"): ("nature", "trekking"),
    ("adventure", "camping"): ("nature", "trekking"),
    ("restaurants", "vegetarian"): ("food", "vegetarian"),
    ("restaurants", "seafood"): ("food", "seafood"),
}

CATEGORY_ALIASES: dict[str, str] = {
    "restaurant": "food",
    "restaurants": "food",
    "dining": "food",
    "cafe": "cafes",
    "coffee": "cafes",
    "attraction": "travel",
    "attractions": "travel",
    "tourist_attraction": "travel",
    "tourist_attractions": "travel",
    "sightseeing": "travel",
    "adventure": "nature",
    "outdoors": "nature",
    "fuel_station": "fuel",
    "gas_station": "fuel",
    "petrol": "fuel",
    "rest_stops": "rest_stop",
}

DEFAULT_EXPLORE_CATEGORIES: tuple[str, ...] = ("food", "cafes", "travel", "nature", "fuel")

# Rule R15: Hard deny-list preventing inference/storage of sensitive personal traits
SENSITIVE_TRAIT_DENYLIST: frozenset[str] = frozenset(
    {
        "religion",
        "religious",
        "church",
        "mosque",
        "temple",
        "synagogue",
        "hindu_temple",
        "place_of_worship",
        "political",
        "politics",
        "health_condition",
        "medical_condition",
        "disability",
        "sexual_orientation",
        "ethnicity",
        "caste",
        "race",
    }
)

# Official Google Places API (New) primary/secondary types -> (canonical_category, subcategory)
GOOGLE_TYPE_TO_TAXONOMY: dict[str, tuple[str, str | None]] = {
    "restaurant": ("food", None),
    "indian_restaurant": ("food", "indian"),
    "south_indian_restaurant": ("food", "kerala_cuisine"),
    "vegetarian_restaurant": ("food", "vegetarian"),
    "vegan_restaurant": ("food", "vegetarian"),
    "seafood_restaurant": ("food", "seafood"),
    "fast_food_restaurant": ("food", "fast_food"),
    "meal_takeaway": ("food", "fast_food"),
    "meal_delivery": ("food", None),
    "fine_dining_restaurant": ("food", None),
    "chinese_restaurant": ("food", None),
    "italian_restaurant": ("food", None),
    "middle_eastern_restaurant": ("food", None),
    "cafe": ("cafes", "coffee"),
    "coffee_shop": ("cafes", "coffee"),
    "bakery": ("cafes", "bakery"),
    "ice_cream_shop": ("cafes", "desserts"),
    "dessert_shop": ("cafes", "desserts"),
    "tea_house": ("cafes", "tea_house"),
    "tourist_attraction": ("travel", "tourist_attractions"),
    "historical_landmark": ("travel", "heritage"),
    "monument": ("travel", "heritage"),
    "museum": ("travel", "museums"),
    "art_gallery": ("travel", "museums"),
    "cultural_landmark": ("travel", "heritage"),
    "park": ("nature", "parks"),
    "national_park": ("nature", "parks"),
    "garden": ("nature", "gardens"),
    "botanical_garden": ("nature", "gardens"),
    "hiking_area": ("nature", "trekking"),
    "natural_feature": ("nature", "scenic_viewpoints"),
    "scenic_spot": ("nature", "scenic_viewpoints"),
    "waterfall": ("nature", "waterfalls"),
    "beach": ("nature", "beaches"),
    "shopping_mall": ("shopping", "malls"),
    "market": ("shopping", "markets"),
    "department_store": ("shopping", "local_shopping"),
    "gift_shop": ("shopping", "local_shopping"),
    "supermarket": ("shopping", "local_shopping"),
    "movie_theater": ("entertainment", "cinema"),
    "amusement_park": ("entertainment", "amusement"),
    "bowling_alley": ("entertainment", "recreation"),
    "gas_station": ("fuel", "gas_station"),
    "electric_vehicle_charging_station": ("fuel", "ev_charging"),
    "rest_stop": ("rest_stop", "rest_area"),
    "lodging": ("rest_stop", "lodging"),
    "hotel": ("rest_stop", "lodging"),
    "pharmacy": ("rest_stop", "pharmacy"),
    "hospital": ("rest_stop", "hospital"),
    "resort_hotel": ("lifestyle", "resorts"),
    "spa": ("lifestyle", "wellness"),
}

# Canonical category -> official Google Places API (New) Table A types for searchNearby
CATEGORY_TO_GOOGLE_INCLUDED_TYPES: dict[str, tuple[str, ...]] = {
    "food": ("restaurant", "indian_restaurant", "vegetarian_restaurant", "fast_food_restaurant"),
    "cafes": ("cafe", "coffee_shop", "bakery"),
    "travel": ("tourist_attraction", "historical_landmark", "museum"),
    "nature": ("park", "national_park", "hiking_area", "beach"),
    "shopping": ("shopping_mall", "market", "gift_shop"),
    "entertainment": ("movie_theater", "amusement_park"),
    "fuel": ("gas_station", "electric_vehicle_charging_station"),
    "rest_stop": ("rest_stop", "pharmacy", "lodging"),
    "lifestyle": ("resort_hotel", "spa"),
}

CATEGORY_TO_SEARCH_QUERY: dict[str, str] = {
    "food": "restaurant",
    "cafes": "cafe coffee shop",
    "travel": "tourist attraction heritage landmark",
    "nature": "scenic viewpoint park waterfall nature",
    "shopping": "shopping mall local market",
    "entertainment": "cinema entertainment recreation",
    "fuel": "fuel gas petrol station",
    "rest_stop": "highway rest stop",
    "lifestyle": "resort spa",
}


def normalize_category_and_sub(
    category: str,
    subcategory: str | None = None,
) -> tuple[str, str | None]:
    """Normalize a user or provider category/subcategory into canonical taxonomy form."""
    cat = category.strip().lower().replace(" ", "_").replace("-", "_")
    sub = subcategory.strip().lower().replace(" ", "_").replace("-", "_") if subcategory else None

    if sub and (cat, sub) in SUBCATEGORY_ALIASES:
        return SUBCATEGORY_ALIASES[(cat, sub)]
    cat = CATEGORY_ALIASES.get(cat, cat)
    if cat not in TAXONOMY:
        return ("unmapped", None)
    if sub and sub not in TAXONOMY[cat]:
        return (cat, None)
    return (cat, sub)


def map_google_place_types(
    primary_type: str | None,
    provider_types: Sequence[str],
) -> tuple[str, str | None]:
    """Map Google Places API (New) types into `(canonical_category, subcategory)`.

    Returns `("unmapped", None)` when no mapping exists (ALG-3: never guess).
    """
    candidates: list[str] = []
    if primary_type and primary_type.strip():
        candidates.append(primary_type.strip().lower())
    for t in provider_types:
        cleaned = t.strip().lower()
        if cleaned and cleaned not in candidates:
            candidates.append(cleaned)

    for g_type in candidates:
        if g_type in GOOGLE_TYPE_TO_TAXONOMY:
            return GOOGLE_TYPE_TO_TAXONOMY[g_type]
        if g_type.endswith("_restaurant"):
            return ("food", None)
    return ("unmapped", None)


def is_sensitive_trait(term: str) -> bool:
    """Return True if a category/keyword falls under the Rule R15 sensitive deny-list."""
    cleaned = term.strip().lower().replace(" ", "_").replace("-", "_")
    return cleaned in SENSITIVE_TRAIT_DENYLIST


def google_types_for_categories(categories: Sequence[str]) -> list[str]:
    """Resolve user-selected canonical categories into Google `includedTypes` (max 50)."""
    normalized = [normalize_category_and_sub(c)[0] for c in categories if c and c.strip()]
    valid = [c for c in normalized if c in CATEGORY_TO_GOOGLE_INCLUDED_TYPES]
    if not valid:
        valid = list(DEFAULT_EXPLORE_CATEGORIES)
    types: list[str] = []
    for cat in valid:
        for g_type in CATEGORY_TO_GOOGLE_INCLUDED_TYPES[cat]:
            if g_type not in types:
                types.append(g_type)
    return types[:20]


def strategy_name_for_category(category: str) -> str:
    """Map canonical category to one of the 8 locked ALG-1 strategy rows."""
    if category in {"food", "cafes"}:
        return "restaurant_cafe"
    if category == "travel":
        return "tourist_attraction"
    if category == "nature":
        return "nature_outdoor"
    if category == "shopping":
        return "shopping"
    if category == "entertainment":
        return "entertainment"
    if category == "fuel":
        return "fuel_station"
    if category == "rest_stop":
        return "rest_stop"
    return "default"
