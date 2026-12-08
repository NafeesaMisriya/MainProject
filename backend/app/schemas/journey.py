"""Journey state schemas enforcing Destination Invariant."""

from typing import Literal

from pydantic import BaseModel, Field

from app.schemas.common import GeoPoint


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

