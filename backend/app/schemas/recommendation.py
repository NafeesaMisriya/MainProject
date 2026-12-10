"""Recommendation request and response schemas."""

from datetime import datetime
from typing import Literal

from pydantic import BaseModel, Field

from app.schemas.common import GeoPoint
from app.schemas.place import CanonicalPlace
from app.schemas.preferences import UserPreferencesSchema
from app.schemas.route import RoutePlan


class ExploreRequest(BaseModel):
    """Explore-mode discovery request (no destination required)."""

    current_location: GeoPoint
    radius_meters: int | None = Field(default=None, ge=250, le=50000)
    categories: list[str] | None = None
    focus_category: str | None = None
    focus_attribute: str | None = None
    context_preset: str | None = None
    trip_purpose: str | None = None
    local_hour: int | None = Field(default=None, ge=0, le=23)
    preferences: UserPreferencesSchema | None = None
    previously_shown_place_ids: list[str] = Field(default_factory=list)
    limit: int = Field(default=15, ge=1, le=50)


class RouteRecommendationRequest(BaseModel):
    """Destination-mode route-aware discovery request."""

    current_location: GeoPoint
    destination: GeoPoint
    destination_name: str | None = None
    encoded_polyline: str | None = None
    route_geometry: list[GeoPoint] | None = None
    route_id: str | None = None
    exclude_passed: bool = True
    categories: list[str] | None = None
    focus_category: str | None = None
    trip_purpose: str | None = None
    local_hour: int | None = Field(default=None, ge=0, le=23)
    max_detour_minutes: int = Field(default=15, ge=1, le=120)
    preferences: UserPreferencesSchema | None = None
    previously_shown_place_ids: list[str] = Field(default_factory=list)
    limit: int = Field(default=15, ge=1, le=50)


class ScoreComponent(BaseModel):
    """Explainable individual score contribution."""

    factor: str
    weight: float
    value: float
    reason: str | None = None


class RecommendationItem(BaseModel):
    """Ranked recommendation returned to the mobile app."""

    place: CanonicalPlace
    score: float = Field(ge=0.0, le=1.0)
    reasons: list[str] = Field(default_factory=list)
    score_breakdown: list[ScoreComponent] = Field(default_factory=list)
    distance_from_current_gps_m: float | None = None
    distance_along_route_m: float | None = None
    detour_minutes: float | None = None
    detour_distance_meters: float | None = None
    detour_distance_m: float | None = None


class RecommendationFeedResponse(BaseModel):
    """Unified recommendation feed payload for Explore and Destination modes."""

    mode: Literal["explore", "destination"]
    generated_at: datetime
    recommendations: list[RecommendationItem] = Field(default_factory=list)
    route: RoutePlan | None = None
    limited_mode: bool = False
    limited_reason: str | None = None
    provider_used: str
    attribution: str

