"""User preferences schema with sensible defaults for missing preferences."""

from typing import Literal

from pydantic import BaseModel, Field

DEFAULT_CATEGORIES: list[str] = [
    "cafe",
    "restaurant",
    "tourist_attraction",
    "fuel",
    "pharmacy",
]


class UserPreferencesSchema(BaseModel):
    """Configurable user preferences; defaults prevent an empty experience."""

    categories: list[str] = Field(default_factory=lambda: list(DEFAULT_CATEGORIES))
    preferred_radius_meters: int = Field(default=3000, ge=250, le=50000)
    price_preference: Literal["budget", "moderate", "premium"] | None = None
    dietary_preferences: list[str] = Field(default_factory=list)
    accessibility_needs: list[str] = Field(default_factory=list)
    voice_alerts_enabled: bool = True
    alert_frequency: Literal["low", "normal", "high"] = "normal"

