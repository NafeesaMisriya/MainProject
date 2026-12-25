"""Provider-agnostic domain models returned by Google Maps Platform adapters."""

from __future__ import annotations

from datetime import UTC, datetime
from typing import Literal

from pydantic import BaseModel, Field


class LatLngPoint(BaseModel):
    latitude: float = Field(ge=-90.0, le=90.0)
    longitude: float = Field(ge=-180.0, le=180.0)


class PlaceProvenance(BaseModel):
    provider: Literal["google_places_new"] = "google_places_new"
    provider_place_id: str
    retrieved_at: datetime = Field(default_factory=lambda: datetime.now(UTC))
    field_mask_profile: str
    field_verification_status: Literal["verified", "partial"] = "verified"


class NormalizedPlace(BaseModel):
    """Canonical Place model decoupled from raw Google Places JSON.

    Missing attributes remain `None` (Rule R9 — zero fabrication).
    """

    place_id: str
    name: str
    latitude: float = Field(ge=-90.0, le=90.0)
    longitude: float = Field(ge=-180.0, le=180.0)
    primary_type: str | None = None
    provider_types: list[str] = Field(default_factory=list)
    formatted_address: str | None = None
    business_status: str | None = None
    rating: float | None = Field(default=None, ge=1.0, le=5.0)
    review_count: int | None = Field(default=None, ge=0)
    price_level: int | None = Field(default=None, ge=0, le=4)
    open_now: bool | None = None
    opening_hours_text: list[str] = Field(default_factory=list)
    cuisine_tags: list[str] = Field(default_factory=list)
    dietary_tags: list[str] = Field(default_factory=list)
    provenance: PlaceProvenance


class AutocompleteSuggestion(BaseModel):
    place_id: str
    main_text: str
    secondary_text: str | None = None
    full_text: str


class RouteStep(BaseModel):
    instruction: str
    maneuver: str | None = None
    distance_meters: int = Field(ge=0)
    duration_seconds: int = Field(ge=0)
    start_lat: float | None = None
    start_lng: float | None = None
    end_lat: float | None = None
    end_lng: float | None = None


class RouteAlternative(BaseModel):
    route_id: str
    encoded_polyline: str
    points: list[LatLngPoint]
    distance_meters: int = Field(ge=0)
    duration_seconds: int = Field(ge=0)
    static_duration_seconds: int | None = Field(default=None, ge=0)
    steps: list[RouteStep] = Field(default_factory=list)
    is_selected: bool = False
    summary_label: str = "Recommended route"
    traffic_data_source: Literal["live", "static"] = "static"


class RouteMatrixElement(BaseModel):
    origin_index: int
    destination_index: int
    distance_meters: int | None = None
    duration_seconds: int | None = None
    condition: str = "ROUTE_NOT_FOUND"
    ok: bool = False
    error_message: str | None = None


class ExactDetourResult(BaseModel):
    place_id: str
    detour_distance_meters: int = Field(ge=0)
    detour_duration_seconds: int = Field(ge=0)
    leg_to_place_seconds: int | None = Field(default=None, ge=0)
    method: Literal["route_matrix", "compute_routes_fallback"]
