"""Card-free Gemini Free-Tier conversational voice agent service with strict zero-fabrication."""

import json
import logging
from typing import Any

import httpx
from pydantic import ValidationError

from app.core.budget import RequestBudgetGuard
from app.core.config import Settings
from app.schemas.voice import VoiceConverseRequest, VoiceConverseResponse

logger = logging.getLogger("routewise.voice_agent")

_GEMINI_BASE_URL = "https://generativelanguage.googleapis.com/v1beta/models"

_ALLOWED_ACTIONS = [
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

_CANONICAL_CATEGORIES = {
    "restaurant",
    "cafe",
    "fuel",
    "tourist_attraction",
    "park",
    "pharmacy",
    "hospital",
    "atm",
    "hotel",
    "parking",
    "restroom",
}

_GEMINI_RESPONSE_SCHEMA: dict[str, Any] = {
    "type": "OBJECT",
    "properties": {
        "action": {"type": "STRING", "enum": _ALLOWED_ACTIONS},
        "reply": {"type": "STRING"},
        "category": {"type": "STRING", "nullable": True},
        "trip_purpose": {"type": "STRING", "nullable": True},
        "ordinal_index": {"type": "INTEGER", "nullable": True},
        "uses_deictic_reference": {"type": "BOOLEAN"},
        "destination_query": {"type": "STRING", "nullable": True},
        "route_preference": {
            "type": "STRING",
            "enum": ["fastest", "shortest", "easiest"],
            "nullable": True,
        },
        "avoid_tolls": {"type": "BOOLEAN", "nullable": True},
        "avoid_highways": {"type": "BOOLEAN", "nullable": True},
        "alternative_index": {"type": "INTEGER", "nullable": True},
    },
    "required": ["action", "reply", "uses_deictic_reference"],
}

_SYSTEM_INSTRUCTION = (
    "You are RouteWise, a calm, concise, Siri-like in-car travel and navigation assistant. "
    "Convert the user's natural speech into one structured JSON action that the app will execute "
    "through its real map, routing, and recommendation services.\n"
    "STRICT ZERO-FABRICATION RULES:\n"
    "1. NEVER invent or guess place names, ratings, review counts, opening hours, restaurant menus, "
    "popular dishes, prices/budgets, distances, detour times, traffic conditions, or ETAs. Only "
    "mention places and details explicitly present in the provided live context JSON.\n"
    "2. If the user asks for a type of place (e.g. 'I am hungry', 'need petrol', 'coffee on the way', "
    "'vegetarian restaurant', 'clean restroom', 'scenic spot'), choose action='find_category' with "
    "category set to one of: restaurant, cafe, fuel, tourist_attraction, park, pharmacy, hospital, "
    "atm, hotel, parking, restroom.\n"
    "3. If the user wants to travel to a named city or place (e.g. 'Take me to Munnar', "
    "'Drive to Lulu Mall Kochi'), choose action='navigate_to_destination' with destination_query.\n"
    "4. If the user refers to one of visible_recommendations by position ('the second one') or by "
    "matching one of the listed place names, set ordinal_index (0-based index into "
    "visible_recommendations). If they say 'that one' or 'add it', set uses_deictic_reference=true.\n"
    "5. For 'stop at X' / 'add X as a stop' / 'go there' referring to a visible recommendation, "
    "use action='add_stop_or_navigate'. For 'why did you pick it', use action='why_place'. "
    "For 'how far is it' / 'what is the detour', use action='ask_detour_or_distance'.\n"
    "6. For route preferences ('fastest', 'shortest', 'easiest', 'avoid tolls', 'avoid highways', "
    "'take the second route'), use action='select_route_option'.\n"
    "7. If the request is genuinely ambiguous and cannot be safely resolved from context, "
    "use action='clarify' with a short, polite clarifying question.\n"
    "8. Keep 'reply' natural, warm, and brief (1-2 short spoken sentences max, suitable while driving). "
    "For tool actions where the app will fetch live results (such as find_category or "
    "navigate_to_destination), keep reply very short (e.g. 'Looking for cafes along your route.')."
)


class GeminiVoiceAgentService:
    """Conversational voice intent + reply planner backed by Gemini API Free Tier."""

    def __init__(
        self,
        settings: Settings,
        budget: RequestBudgetGuard,
        http_client: httpx.AsyncClient | None = None,
    ) -> None:
        self._settings = settings
        self._budget = budget
        self._http_client = http_client

    @staticmethod
    def _fallback() -> VoiceConverseResponse:
        return VoiceConverseResponse(
            action="reply_only",
            reply="",
            provider_used="fallback",
            fallback_used=True,
        )

    @staticmethod
    def _build_user_prompt(payload: VoiceConverseRequest) -> str:
        context_obj = {
            "mode": payload.mode,
            "destination_name": payload.destination_name,
            "remaining_distance_m": payload.remaining_distance_m,
            "remaining_duration_s": payload.remaining_duration_s,
            "next_instruction": payload.next_instruction,
            "planned_stops": payload.planned_stops,
            "preferred_categories": payload.preferred_categories,
            "dietary_preference": payload.dietary_preference,
            "budget_preference": payload.budget_preference,
            "last_mentioned_place_id": payload.last_mentioned_place_id,
            "visible_recommendations": [
                {
                    "index": idx,
                    "id": item.id,
                    "name": item.name,
                    "category": item.category,
                    "distance_m": item.distance_m,
                    "detour_distance_m": item.detour_distance_m,
                    "detour_duration_s": item.detour_duration_s,
                    "reason": item.reason,
                }
                for idx, item in enumerate(payload.visible_recommendations)
            ],
            "recent_turns": [
                {"role": turn.role, "text": turn.text} for turn in payload.recent_turns
            ],
        }
        return (
            f"Live RouteWise context JSON:\n{json.dumps(context_obj, ensure_ascii=False)}\n\n"
            f"User utterance: {payload.utterance.strip()}"
        )

    async def converse(self, payload: VoiceConverseRequest) -> VoiceConverseResponse:
        """Plan a structured voice action via Gemini Free Tier, falling back cleanly on any issue."""
        api_key = (
            self._settings.gemini_api_key.get_secret_value().strip()
            if self._settings.gemini_api_key is not None
            else ""
        )
        if not api_key:
            return self._fallback()

        prov_decision = self._budget.check_and_consume_provider_quota("gemini")
        if not prov_decision.allowed:
            logger.info(
                "Gemini voice quota limit reached; falling back to local parser",
                extra={"reason": prov_decision.reason},
            )
            return self._fallback()

        model = self._settings.gemini_model.strip() or "gemini-2.5-flash"
        url = f"{_GEMINI_BASE_URL}/{model}:generateContent"
        generation_config: dict[str, Any] = {
            "temperature": 0.2,
            "maxOutputTokens": 512,
            "responseMimeType": "application/json",
            "responseSchema": _GEMINI_RESPONSE_SCHEMA,
        }
        # Disable internal thinking tokens on Gemini 2.5 models so structured JSON
        # stays fast (<1s) and is never truncated by thinking output tokens.
        if model.startswith("gemini-2.5"):
            generation_config["thinkingConfig"] = {"thinkingBudget": 0}
        request_body: dict[str, Any] = {
            "systemInstruction": {"parts": [{"text": _SYSTEM_INSTRUCTION}]},
            "contents": [
                {
                    "role": "user",
                    "parts": [{"text": self._build_user_prompt(payload)}],
                }
            ],
            "generationConfig": generation_config,
        }
        headers = {
            "Content-Type": "application/json",
            "x-goog-api-key": api_key,
        }

        try:
            if self._http_client is not None:
                response = await self._http_client.post(
                    url, json=request_body, headers=headers, timeout=5.5
                )
            else:
                async with httpx.AsyncClient(timeout=5.5) as client:
                    response = await client.post(url, json=request_body, headers=headers)
        except (httpx.HTTPError, TimeoutError) as exc:
            logger.warning(
                "Gemini voice request failed; falling back to local parser",
                extra={"error_type": type(exc).__name__},
            )
            return self._fallback()

        if response.status_code != 200:
            logger.warning(
                "Gemini voice API returned non-200 status; falling back",
                extra={"status_code": response.status_code},
            )
            return self._fallback()

        return self._parse_gemini_response(response)

    def _parse_gemini_response(self, response: httpx.Response) -> VoiceConverseResponse:
        try:
            raw = response.json()
            candidates = raw.get("candidates") or []
            if not candidates:
                return self._fallback()
            parts = candidates[0].get("content", {}).get("parts") or []
            if not parts:
                return self._fallback()
            # Prefer non-thought text parts in case a thinking model includes thought blocks.
            text_parts = [
                str(p.get("text") or "").strip()
                for p in parts
                if isinstance(p, dict)
                and p.get("thought") is not True
                and str(p.get("text") or "").strip()
            ]
            text = text_parts[-1] if text_parts else (parts[0].get("text") or "").strip()
            if not text:
                return self._fallback()
            parsed = json.loads(text)
            if not isinstance(parsed, dict):
                return self._fallback()

            category = parsed.get("category")
            if isinstance(category, str):
                normalized_cat = category.strip().lower()
                parsed["category"] = (
                    normalized_cat if normalized_cat in _CANONICAL_CATEGORIES else None
                )
            else:
                parsed["category"] = None

            parsed["provider_used"] = "gemini"
            parsed["fallback_used"] = False
            return VoiceConverseResponse.model_validate(parsed)
        except (ValueError, KeyError, IndexError, TypeError, ValidationError):
            logger.warning("Failed to parse Gemini structured JSON; falling back")
            return self._fallback()

