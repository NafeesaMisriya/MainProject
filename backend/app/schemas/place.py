"""Provider-agnostic place and geocoding schemas."""

from typing import Literal

from pydantic import BaseModel, Field

from app.schemas.common import GeoPoint


class CanonicalPlace(BaseModel):
    """Normalized place representation; unavailable open-data fields stay None."""

    place_id: str
    provider: str
    name: str
    category: str
    categories: list[str] = Field(default_factory=list)
    location: GeoPoint
    address: str | None = None
    distance_meters: float | None = Field(default=None, ge=0.0)
    rating: float | None = Field(default=None, ge=0.0, le=5.0)
    review_count: int | None = Field(default=None, ge=0)
    price_level: int | None = Field(default=None, ge=0, le=4)
    open_now: bool | None = None
    opening_hours_text: str | None = None
    phone: str | None = None
    website: str | None = None
    photo_url: str | None = None
    highlights: list[str] = Field(default_factory=list)
    cuisine_specialities: list[str] = Field(default_factory=list)
    dietary_tags: list[str] = Field(default_factory=list)
    popular_dishes: list[str] = Field(default_factory=list)
    data_availability: dict[str, Literal["available", "unavailable"]] = Field(
        default_factory=lambda: {
            "rating": "unavailable",
            "opening_hours": "unavailable",
            "photo": "unavailable",
        }
    )
    attribution: str


class GeocodeCandidate(BaseModel):
    """Provider-agnostic geocoding result."""

    place_id: str
    provider: str
    name: str
    formatted_address: str | None = None
    location: GeoPoint
    country: str | None = None
    region: str | None = None
    attribution: str

