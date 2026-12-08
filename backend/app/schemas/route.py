"""Provider-agnostic routing and advisory step schemas."""

from pydantic import BaseModel, Field

from app.schemas.common import GeoPoint


class RouteWaypoint(BaseModel):
    """Ordered waypoint for route computation."""

    place_id: str | None = None
    name: str | None = None
    location: GeoPoint


class RouteStep(BaseModel):
    """Single advisory turn/maneuver step from routing provider."""

    instruction: str
    distance_meters: float = Field(ge=0.0)
    duration_seconds: float = Field(ge=0.0)
    maneuver_type: str | None = None


class RoutePlan(BaseModel):
    """Normalized route geometry and advisory step instructions."""

    provider: str
    encoded_polyline: str | None = None
    geometry_points: list[GeoPoint] = Field(default_factory=list)
    distance_meters: float = Field(ge=0.0)
    duration_seconds: float = Field(ge=0.0)
    steps: list[RouteStep] = Field(default_factory=list)
    attribution: str
    is_advisory: bool = True

