"""Tests for card-free Gemini Free-Tier voice agent endpoint and fallback handling."""

import json

import httpx
import pytest
from app.core.budget import RequestBudgetGuard
from app.core.config import Settings
from app.main import create_app
from app.services.voice_agent_service import GeminiVoiceAgentService
from fastapi.testclient import TestClient


def _make_settings(**overrides) -> Settings:
    defaults = {
        "app_env": "development",
        "debug": True,
        "database_url": "sqlite+aiosqlite:///:memory:",
        "places_provider": "local_fixture",
        "routing_provider": "local_fixture",
        "geocoding_provider": "local_fixture",
        "allow_debug_quota_override": False,
    }
    defaults.update(overrides)
    return Settings(**defaults)


def test_voice_converse_missing_api_key_returns_clean_fallback() -> None:
    app = create_app(settings_override=_make_settings(gemini_api_key=None))
    with TestClient(app) as client:
        res = client.post(
            "/api/v1/voice/converse",
            json={"utterance": "I am starving, find somewhere to eat"},
            headers={"X-RouteWise-Client-Id": "guest-voice-nokey"},
        )
    assert res.status_code == 200
    body = res.json()
    assert body["provider_used"] == "fallback"
    assert body["fallback_used"] is True


def test_voice_converse_gemini_structured_action_and_header_auth() -> None:
    captured_requests: list[httpx.Request] = []

    def handler(request: httpx.Request) -> httpx.Response:
        captured_requests.append(request)
        payload = {
            "candidates": [
                {
                    "content": {
                        "parts": [
                            {
                                "text": json.dumps(
                                    {
                                        "action": "find_category",
                                        "reply": "Looking for restaurants along your route.",
                                        "category": "restaurant",
                                        "uses_deictic_reference": False,
                                    }
                                )
                            }
                        ]
                    }
                }
            ]
        }
        return httpx.Response(200, json=payload)

    settings = _make_settings(
        gemini_api_key="test-gemini-secret-key",
        gemini_model="gemini-2.5-flash",
    )
    app = create_app(settings_override=settings)
    mock_client = httpx.AsyncClient(transport=httpx.MockTransport(handler))
    app.state.voice_agent = GeminiVoiceAgentService(
        settings=settings,
        budget=app.state.budget,
        http_client=mock_client,
    )

    with TestClient(app) as client:
        res = client.post(
            "/api/v1/voice/converse",
            json={
                "utterance": "I am really hungry, anything good ahead?",
                "mode": "navigating",
                "destination_name": "Munnar",
                "remaining_distance_m": 42000,
                "remaining_duration_s": 3100,
                "preferred_categories": ["restaurant", "cafe"],
                "dietary_preference": "vegetarian",
                "visible_recommendations": [
                    {
                        "id": "p1",
                        "name": "Saravana Bhavan",
                        "category": "restaurant",
                        "distance_m": 1200,
                        "detour_distance_m": 300,
                        "detour_duration_s": 120,
                        "reason": "Matches your vegetarian preference",
                    }
                ],
                "recent_turns": [
                    {"role": "user", "text": "Take me to Munnar"},
                    {"role": "assistant", "text": "Route preview ready to Munnar."},
                ],
            },
            headers={"X-RouteWise-Client-Id": "guest-voice-ok"},
        )

    assert res.status_code == 200
    body = res.json()
    assert body["action"] == "find_category"
    assert body["category"] == "restaurant"
    assert body["provider_used"] == "gemini"
    assert body["fallback_used"] is False
    assert "restaurants" in body["reply"].lower()

    assert len(captured_requests) == 1
    req = captured_requests[0]
    assert req.headers.get("x-goog-api-key") == "test-gemini-secret-key"
    assert "key=" not in str(req.url)
    assert "gemini-2.5-flash:generateContent" in str(req.url)
    sent_json = json.loads(req.content.decode("utf-8"))
    assert sent_json["generationConfig"]["maxOutputTokens"] == 512
    assert sent_json["generationConfig"]["thinkingConfig"] == {"thinkingBudget": 0}


@pytest.mark.asyncio
async def test_voice_agent_skips_thought_parts_when_parsing_gemini_json() -> None:
    def handler(_request: httpx.Request) -> httpx.Response:
        return httpx.Response(
            200,
            json={
                "candidates": [
                    {
                        "content": {
                            "parts": [
                                {"thought": True, "text": "internal reasoning"},
                                {
                                    "text": json.dumps(
                                        {
                                            "action": "find_category",
                                            "reply": "Searching for fuel stations ahead.",
                                            "category": "fuel",
                                            "uses_deictic_reference": False,
                                        }
                                    )
                                },
                            ]
                        }
                    }
                ]
            },
        )

    from app.schemas.voice import VoiceConverseRequest

    settings = _make_settings(gemini_api_key="test-key", gemini_model="gemini-2.5-flash")
    svc = GeminiVoiceAgentService(
        settings=settings,
        budget=RequestBudgetGuard(settings),
        http_client=httpx.AsyncClient(transport=httpx.MockTransport(handler)),
    )
    res = await svc.converse(VoiceConverseRequest(utterance="I need petrol soon"))
    assert res.fallback_used is False
    assert res.provider_used == "gemini"
    assert res.action == "find_category"
    assert res.category == "fuel"


@pytest.mark.asyncio
async def test_voice_agent_service_429_and_malformed_json_fallback() -> None:
    settings = _make_settings(gemini_api_key="test-key")

    # 1. Upstream HTTP 429 rate-limit -> clean fallback
    client_429 = httpx.AsyncClient(
        transport=httpx.MockTransport(lambda _r: httpx.Response(429, text="quota"))
    )
    service_429 = GeminiVoiceAgentService(
        settings=settings,
        budget=RequestBudgetGuard(settings),
        http_client=client_429,
    )
    from app.schemas.voice import VoiceConverseRequest

    res_429 = await service_429.converse(
        VoiceConverseRequest(utterance="Find me a good cafe")
    )
    assert res_429.fallback_used is True
    assert res_429.provider_used == "fallback"

    # 2. Malformed JSON from model -> clean fallback
    client_bad = httpx.AsyncClient(
        transport=httpx.MockTransport(
            lambda _r: httpx.Response(
                200,
                json={"candidates": [{"content": {"parts": [{"text": "not-json"}]}}]},
            )
        )
    )
    service_bad = GeminiVoiceAgentService(
        settings=settings,
        budget=RequestBudgetGuard(settings),
        http_client=client_bad,
    )
    res_bad = await service_bad.converse(
        VoiceConverseRequest(utterance="Find me a good cafe")
    )
    assert res_bad.fallback_used is True
    assert res_bad.provider_used == "fallback"


def test_voice_converse_respects_user_voice_quota() -> None:
    calls = 0

    def handler(_request: httpx.Request) -> httpx.Response:
        nonlocal calls
        calls += 1
        return httpx.Response(
            200,
            json={
                "candidates": [
                    {
                        "content": {
                            "parts": [
                                {
                                    "text": json.dumps(
                                        {
                                            "action": "clarify",
                                            "reply": "Which stop did you want to add?",
                                            "uses_deictic_reference": False,
                                        }
                                    )
                                }
                            ]
                        }
                    }
                ]
            },
        )

    settings = _make_settings(
        gemini_api_key="test-key",
        guest_daily_voice_limit=1,
    )
    app = create_app(settings_override=settings)
    app.state.voice_agent = GeminiVoiceAgentService(
        settings=settings,
        budget=app.state.budget,
        http_client=httpx.AsyncClient(transport=httpx.MockTransport(handler)),
    )

    with TestClient(app) as client:
        first = client.post(
            "/api/v1/voice/converse",
            json={"utterance": "Add that one"},
            headers={"X-RouteWise-Client-Id": "guest-quota-1"},
        )
        second = client.post(
            "/api/v1/voice/converse",
            json={"utterance": "Add that one too"},
            headers={"X-RouteWise-Client-Id": "guest-quota-1"},
        )

    assert first.status_code == 200
    assert first.json()["provider_used"] == "gemini"
    assert first.json()["action"] == "clarify"
    assert second.status_code == 200
    assert second.json()["fallback_used"] is True
    assert calls == 1
