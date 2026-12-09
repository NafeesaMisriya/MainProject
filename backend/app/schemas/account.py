"""Schemas for Phase Z8 authentication profile, consent, data export, and deletion."""

from datetime import datetime
from typing import Literal

from pydantic import BaseModel, Field

from app.schemas.preferences import UserPreferencesSchema


class QuotaLimitsSchema(BaseModel):
    daily_explore_limit: int
    daily_route_limit: int
    daily_search_limit: int


class AccountProfileResponse(BaseModel):
    user_key: str
    tier: Literal["guest", "user"]
    is_authenticated: bool
    display_name: str | None = None
    policy_version: str
    consent_accepted: bool
    consent_accepted_at: datetime | None = None
    quotas: QuotaLimitsSchema


class ConsentRequest(BaseModel):
    policy_version: str = Field(min_length=1, max_length=32)


class ConsentResponse(BaseModel):
    policy_version: str
    required_policy_version: str
    accepted: bool
    accepted_at: datetime | None = None


class ExportedSavedPlace(BaseModel):
    place_id: str
    provider: str
    collection: str
    user_note: str | None = None
    created_at: datetime


class ExportedConsent(BaseModel):
    policy_version: str
    accepted_at: datetime


class AccountDataExportResponse(BaseModel):
    exported_at: datetime
    user_key: str
    tier: Literal["guest", "user"]
    display_name: str | None = None
    location_history_stored: bool = False
    preferences: UserPreferencesSchema
    consents: list[ExportedConsent] = Field(default_factory=list)
    saved_places: list[ExportedSavedPlace] = Field(default_factory=list)
    feedback_count: int = 0
    journeys_count: int = 0


class DeleteAccountRequest(BaseModel):
    confirmed: bool = False


class DeleteAccountResponse(BaseModel):
    deleted: bool
    user_key: str


class MigrateGuestRequest(BaseModel):
    guest_client_id: str = Field(min_length=1, max_length=120)
    local_preferences: UserPreferencesSchema | None = None


class MigrateGuestResponse(BaseModel):
    migrated: bool
    preferences_adopted: bool
    saved_places_merged: int
    feedback_merged: int
    consents_merged: int
    guest_removed: bool

