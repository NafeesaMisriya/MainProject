"""Journey state schemas enforcing Destination Invariant."""

from typing import Literal

from pydantic import BaseModel, Field

from app.schemas.common import GeoPoint
from app.schemas.route import RoutePlan


class JourneyDestination(BaseModel):
    """Destination or active target reference."""

    place_id: str
    name: str
    location: GeoPoint


class JourneyStopSchema(BaseModel):
    """Intermediate stop with explicit ordering and lifecycle status."""

    stop_id: str
    place_id: str
    name: str
    location: GeoPoint
    sequence: int = Field(ge=1)
    status: Literal["pending", "active", "completed", "skipped"] = "pending"


class JourneyStateSchema(BaseModel):
    """Separate fields preserve original_destination across stop additions."""

    journey_id: str
    mode: Literal["destination", "direct"]
    original_destination: JourneyDestination
    active_target: JourneyDestination | None = None
    stops: list[JourneyStopSchema] = Field(default_factory=list)
    completed_stop_ids: list[str] = Field(default_factory=list)
    skipped_stop_ids: list[str] = Field(default_factory=list)
    status: Literal["active", "completed", "cleared"] = "active"


class StartJourneyRequest(BaseModel):
    origin: GeoPoint
    destination: JourneyDestination
    mode: Literal["destination", "direct"] = "destination"


class AddStopRequest(BaseModel):
    place_id: str = Field(min_length=1, max_length=256)
    name: str = Field(min_length=1, max_length=256)
    location: GeoPoint
    current_location: GeoPoint


class StopActionRequest(BaseModel):
    current_location: GeoPoint


class ReorderStopsRequest(BaseModel):
    stop_ids: list[str] = Field(min_length=1)
    current_location: GeoPoint


class RerouteJourneyRequest(BaseModel):
    current_location: GeoPoint


class ReplaceDestinationRequest(BaseModel):
    new_destination: JourneyDestination
    current_location: GeoPoint
    confirmed: bool = False


class JourneyResponse(BaseModel):
    journey: JourneyStateSchema
    route: RoutePlan | None = None
    limited_mode: bool = False
    limited_reason: str | None = None


