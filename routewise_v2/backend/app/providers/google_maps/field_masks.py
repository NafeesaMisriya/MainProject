"""Centralized, audited X-Goog-FieldMask profiles for Google Maps Platform APIs.

Wildcard (`*`) field masks are strictly forbidden (Rule R20 / google_maps_api_matrix.md)
so RouteWise never accidentally triggers Enterprise or Atmosphere SKU charges.
"""

from __future__ import annotations

from dataclasses import dataclass


@dataclass(frozen=True, slots=True)
class FieldMaskProfile:
    name: str
    sku_tier: str
    mask: str


AUTOCOMPLETE_SESSION = FieldMaskProfile(
    name="AUTOCOMPLETE_SESSION",
    sku_tier="essentials",
    mask=(
        "suggestions.placePrediction.placeId,"
        "suggestions.placePrediction.text,"
        "suggestions.placePrediction.structuredFormat"
    ),
)

DISCOVERY_MINIMAL = FieldMaskProfile(
    name="DISCOVERY_MINIMAL",
    sku_tier="pro",
    mask=(
        "places.id,"
        "places.displayName,"
        "places.location,"
        "places.primaryType,"
        "places.types,"
        "places.formattedAddress,"
        "places.businessStatus"
    ),
)

DISCOVERY_WITH_ROUTING = FieldMaskProfile(
    name="DISCOVERY_WITH_ROUTING",
    sku_tier="pro",
    mask=(
        "places.id,"
        "places.displayName,"
        "places.location,"
        "places.primaryType,"
        "places.types,"
        "places.formattedAddress,"
        "places.businessStatus,"
        "routingSummaries"
    ),
)

PLACE_DETAILS_BASIC = FieldMaskProfile(
    name="PLACE_DETAILS_BASIC",
    sku_tier="pro",
    mask="id,displayName,formattedAddress,location,primaryType,types,businessStatus",
)

PLACE_DETAILS_ENRICHED = FieldMaskProfile(
    name="PLACE_DETAILS_ENRICHED",
    sku_tier="enterprise",
    mask=(
        "id,"
        "displayName,"
        "formattedAddress,"
        "location,"
        "primaryType,"
        "types,"
        "businessStatus,"
        "rating,"
        "userRatingCount,"
        "priceLevel,"
        "regularOpeningHours,"
        "currentOpeningHours"
    ),
)

ROUTES_STANDARD = FieldMaskProfile(
    name="ROUTES_STANDARD",
    sku_tier="essentials",
    mask=(
        "routes.duration,"
        "routes.staticDuration,"
        "routes.distanceMeters,"
        "routes.polyline.encodedPolyline,"
        "routes.legs.distanceMeters,"
        "routes.legs.duration,"
        "routes.legs.steps.navigationInstruction,"
        "routes.legs.steps.distanceMeters,"
        "routes.legs.steps.staticDuration,"
        "routes.legs.steps.startLocation,"
        "routes.legs.steps.endLocation"
    ),
)

ROUTES_TRAFFIC = FieldMaskProfile(
    name="ROUTES_TRAFFIC",
    sku_tier="pro",
    mask=ROUTES_STANDARD.mask,
)

ROUTES_MATRIX_BASIC = FieldMaskProfile(
    name="ROUTES_MATRIX_BASIC",
    sku_tier="essentials",
    mask="originIndex,destinationIndex,duration,distanceMeters,status,condition",
)


def assert_safe_field_mask(mask: str) -> str:
    """Validate that an outgoing X-Goog-FieldMask is non-empty and never uses `*`."""
    cleaned = mask.strip()
    if not cleaned:
        raise ValueError("X-Goog-FieldMask cannot be empty.")
    tokens = [token.strip() for token in cleaned.split(",")]
    if any(token == "*" or token.endswith(".*") or not token for token in tokens):
        raise ValueError(f"Wildcard or invalid X-Goog-FieldMask is forbidden: {mask!r}")
    return cleaned
