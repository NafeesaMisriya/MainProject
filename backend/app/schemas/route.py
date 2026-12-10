"""Provider-agnostic routing, route options, and turn-by-turn maneuver schemas."""

from typing import Literal

from pydantic import BaseModel, Field

from app.schemas.common import GeoPoint


class RouteWaypoint(BaseModel):
    """Ordered waypoint for route computation."""

    place_id: str | None = None
    name: str | None = None
    location: GeoPoint


class RouteOptions(BaseModel):
    """User-configurable zero-cost routing preferences and road avoidances."""

    preference: Literal["fastest", "shortest", "easiest"] = "fastest"
    avoid_tolls: bool = False
    avoid_highways: bool = False
    avoid_ferries: bool = False
    include_alternatives: bool = True

    def cache_signature(self) -> str:
        avoids = ",".join(
            sorted(
                f
                for f, enabled in (
                    ("tolls", self.avoid_tolls),
                    ("highways", self.avoid_highways),
                    ("ferries", self.avoid_ferries),
                )
                if enabled
            )
        )
        alt = "alt1" if self.include_alternatives else "alt0"
        return f"{self.preference}:{avoids or 'none'}:{alt}"


class RouteStep(BaseModel):
    """Single advisory turn/maneuver step from routing provider with geometry indices."""

    instruction: str
    distance_meters: float = Field(ge=0.0)
    duration_seconds: float = Field(ge=0.0)
    maneuver_type: str | None = None
    road_name: str | None = None
    start_point_index: int | None = None
    end_point_index: int | None = None


class RoutePlan(BaseModel):
    """Normalized route geometry, turn-by-turn steps, and honest route metadata."""

    route_id: str = "route-0"
    label: str = "Fastest"
    provider: str
    encoded_polyline: str | None = None
    geometry_points: list[GeoPoint] = Field(default_factory=list)
    distance_meters: float = Field(ge=0.0)
    duration_seconds: float = Field(ge=0.0)
    steps: list[RouteStep] = Field(default_factory=list)
    has_tolls: bool | None = None
    has_highways: bool | None = None
    maneuver_count: int = Field(default=0, ge=0)
    complexity_score: float | None = None
    traffic_data_source: Literal[
        "live", "approximated", "static_estimate", "unavailable"
    ] = "static_estimate"
    attribution: str
    is_advisory: bool = True


class RouteAlternativesRequest(BaseModel):
    """Request body for POST /api/v1/routes/alternatives."""

    origin: GeoPoint
    destination: GeoPoint
    intermediates: list[GeoPoint] = Field(default_factory=list, max_length=5)
    options: RouteOptions = Field(default_factory=RouteOptions)


class RouteAlternativesResponse(BaseModel):
    """Response body containing selected primary route and comparable alternatives."""

    selected_route: RoutePlan | None = None
    alternatives: list[RoutePlan] = Field(default_factory=list)
    limited_mode: bool = False
    limited_reason: str | None = None
    provider_used: str = ""
    attribution: str = ""

