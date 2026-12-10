"""Pydantic schemas for conversational voice assistant requests and structured actions."""

from typing import Literal

from pydantic import BaseModel, Field

VoiceActionType = Literal[
    "find_category",
    "find_purpose",
    "show_more",
    "find_closer",
    "reset_filter",
    "why_place",
    "repeat_last",
    "add_stop_or_navigate",
    "navigate_to_destination",
    "start_navigation",
    "clear_destination",
    "trip_status",
    "next_turn",
    "where_am_i",
    "select_route_option",
    "save_place",
    "recommend_general",
    "least_detour",
    "ask_detour_or_distance",
    "end_session",
    "help",
    "skip_stop",
    "complete_stop",
    "stop_speaking",
    "mute_voice",
    "unmute_voice",
    "clarify",
    "reply_only",
]


class VoiceTurn(BaseModel):
    """Single recent conversational turn for short-lived multi-turn context."""

    role: Literal["user", "assistant"]
    text: str = Field(min_length=1, max_length=320)


class VoiceRecommendationContext(BaseModel):
    """Compact summary of a currently visible recommendation (no fabricated fields)."""

    id: str = Field(min_length=1, max_length=128)
    name: str = Field(min_length=1, max_length=160)
    category: str = Field(min_length=1, max_length=64)
    distance_m: int | None = None
    detour_distance_m: int | None = None
    detour_duration_s: int | None = None
    reason: str | None = Field(default=None, max_length=200)


class VoiceConverseRequest(BaseModel):
    """Live context + user utterance sent to the conversational voice endpoint."""

    utterance: str = Field(min_length=1, max_length=500)
    mode: Literal["explore", "preview", "navigating"] = "explore"
    destination_name: str | None = Field(default=None, max_length=160)
    remaining_distance_m: int | None = None
    remaining_duration_s: int | None = None
    next_instruction: str | None = Field(default=None, max_length=240)
    planned_stops: list[str] = Field(default_factory=list, max_length=10)
    preferred_categories: list[str] = Field(default_factory=list, max_length=15)
    dietary_preference: str | None = Field(default=None, max_length=40)
    budget_preference: str | None = Field(default=None, max_length=40)
    visible_recommendations: list[VoiceRecommendationContext] = Field(
        default_factory=list, max_length=8
    )
    recent_turns: list[VoiceTurn] = Field(default_factory=list, max_length=8)
    last_mentioned_place_id: str | None = Field(default=None, max_length=128)


class VoiceConverseResponse(BaseModel):
    """Structured tool action + natural spoken reply returned to Flutter."""

    action: VoiceActionType
    reply: str = Field(default="", max_length=360)
    category: str | None = Field(default=None, max_length=64)
    trip_purpose: str | None = Field(default=None, max_length=64)
    ordinal_index: int | None = Field(default=None, ge=0, le=10)
    uses_deictic_reference: bool = False
    destination_query: str | None = Field(default=None, max_length=160)
    route_preference: Literal["fastest", "shortest", "easiest"] | None = None
    avoid_tolls: bool | None = None
    avoid_highways: bool | None = None
    alternative_index: int | None = Field(default=None, ge=0, le=5)
    provider_used: Literal["gemini", "fallback"] = "fallback"
    fallback_used: bool = False

