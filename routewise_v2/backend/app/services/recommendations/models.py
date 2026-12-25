"""Typed domain models for the canonical 10-stage recommendation pipeline."""

from __future__ import annotations

from datetime import datetime
from enum import StrEnum

from pydantic import BaseModel, Field

from app.providers.google_maps.models import NormalizedPlace


class TravelMode(StrEnum):
    EXPLORE = "explore"
    DESTINATION_PREVIEW = "destination_preview"
    DESTINATION_ACTIVE = "destination_active"


class MovementState(StrEnum):
    MOVING = "moving"
    STATIONARY = "stationary"
    UNCERTAIN = "uncertain"


class ProfileStatus(StrEnum):
    OK = "ok"
    EMPTY = "empty"
    DISABLED = "disabled"
    LOAD_ERROR = "load_error"


class SelectionOutcome(StrEnum):
    ANNOUNCE_CONFIDENT = "announce_confident"
    ANNOUNCE_CAUTIOUS = "announce_cautious"
    LIST_ONLY = "list_only"
    NONE = "none"


class UserPreferencesInput(BaseModel):
    preferred_categories: list[str] = Field(default_factory=list)
    excluded_categories: list[str] = Field(default_factory=list)
    preferred_cuisines: list[str] = Field(default_factory=list)
    dietary_restrictions: list[str] = Field(default_factory=list)
    strict_dietary: bool = False
    max_price_level: int | None = Field(default=None, ge=0, le=4)
    preferred_radius_meters: int = Field(default=5000, ge=500, le=50000)
    max_detour_minutes: int = Field(default=15, ge=1, le=90)
    max_detour_meters: int = Field(default=5000, ge=250, le=30000)
    personalisation_enabled: bool = True


class InterestNodeScore(BaseModel):
    category: str
    subcategory: str | None = None
    score: float = Field(ge=0.0, le=1.0)
    confidence: float = Field(ge=0.0, le=1.0)
    sources: list[str] = Field(default_factory=list)
    active: bool = True


class UserInterestProfileInput(BaseModel):
    status: ProfileStatus = ProfileStatus.EMPTY
    nodes: list[InterestNodeScore] = Field(default_factory=list)
    profile_confidence: float = Field(default=0.0, ge=0.0, le=1.0)
    category_negative_penalties: dict[str, float] = Field(default_factory=dict)


class CandidateInput(BaseModel):
    place: NormalizedPlace
    gps_distance_meters: float | None = Field(default=None, ge=0.0)
    corridor_distance_meters: float | None = Field(default=None, ge=0.0)
    along_route_meters: float | None = None
    detour_distance_meters: int | None = Field(default=None, ge=0)
    detour_duration_seconds: int | None = Field(default=None, ge=0)
    leg_to_place_seconds: int | None = Field(default=None, ge=0)
    previously_announced_days_ago: float | None = Field(default=None, ge=0.0)
    is_completed_or_planned: bool = False
    is_suppressed: bool = False


class RejectionRecord(BaseModel):
    place_id: str
    place_name: str
    reason: str


class ScoreBreakdown(BaseModel):
    category_strategy: str
    base_score: float = Field(ge=0.0, le=1.0)
    preference_score: float = Field(ge=0.0, le=1.0)
    route_score: float = Field(ge=0.0, le=1.0)
    quality_score: float = Field(ge=0.0, le=1.0)
    opening_score: float = Field(ge=0.0, le=1.0)
    context_score: float = Field(ge=0.0, le=1.0)
    novelty_score: float = Field(ge=0.0, le=1.0)
    interest_similarity: float | None = Field(default=None, ge=0.0, le=1.0)
    negative_penalty: float = Field(default=0.0, ge=0.0, le=1.0)
    alpha: float = Field(default=0.0, ge=0.0, le=1.0)
    beta_eff: float = Field(default=0.0, ge=0.0, le=1.0)
    final_score: float = Field(ge=0.0, le=1.0)
    completeness_kappa: float = Field(ge=0.0, le=1.0)
    evidence_confidence: float = Field(ge=0.0, le=1.0)
    unknown_fields: list[str] = Field(default_factory=list)


class RankedRecommendation(BaseModel):
    place: NormalizedPlace
    canonical_category: str
    canonical_subcategory: str | None = None
    unmapped: bool = False
    gps_distance_meters: float | None = None
    along_route_meters: float | None = None
    detour_distance_meters: int | None = None
    detour_duration_seconds: int | None = None
    breakdown: ScoreBreakdown
    explanation: str
    matched_interests: list[str] = Field(default_factory=list)
    evidence_sources: list[str] = Field(default_factory=list)
    eligible_for_announcement: bool = False


class RecommendationDecision(BaseModel):
    mode: TravelMode
    outcome: SelectionOutcome
    profile_status: ProfileStatus
    fallback_used: bool = False
    best_recommendation: RankedRecommendation | None = None
    recommendations: list[RankedRecommendation] = Field(default_factory=list)
    rejected: list[RejectionRecord] = Field(default_factory=list)
    winner_margin: float | None = None
    top_probability: float | None = None
    winner_confidence: float | None = None
    config_version: str = "v2.0-alg1-5"
    evaluated_at: datetime
