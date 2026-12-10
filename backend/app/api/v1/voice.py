"""Conversational voice endpoint backed by card-free Gemini Free Tier + safe fallback."""

from fastapi import APIRouter, Header, Request

from app.core.auth import resolve_principal
from app.core.budget import (
    DEBUG_QUOTA_OVERRIDE_HEADER,
    resolve_debug_quota_override,
)
from app.schemas.voice import VoiceConverseRequest, VoiceConverseResponse

router = APIRouter(prefix="/voice", tags=["voice"])


@router.post("/converse", response_model=VoiceConverseResponse)
async def converse_voice(
    payload: VoiceConverseRequest,
    request: Request,
    authorization: str | None = Header(default=None),
    x_routewise_client_id: str | None = Header(default=None),
    x_routewise_debug_quota_override: str | None = Header(
        default=None, alias=DEBUG_QUOTA_OVERRIDE_HEADER
    ),
) -> VoiceConverseResponse:
    """Resolve natural speech into a structured RouteWise action and concise spoken reply."""
    principal = await resolve_principal(
        request, authorization=authorization, client_id=x_routewise_client_id
    )
    settings = request.app.state.settings
    budget = request.app.state.budget
    debug_override = resolve_debug_quota_override(
        x_routewise_debug_quota_override, settings
    )

    user_decision = budget.check_and_consume_user_quota(
        user_key=principal.user_key,
        tier=principal.tier,
        endpoint_group="voice",
        debug_override=debug_override,
    )
    if not user_decision.allowed:
        return VoiceConverseResponse(
            action="reply_only",
            reply="",
            provider_used="fallback",
            fallback_used=True,
        )

    voice_agent = request.app.state.voice_agent
    return await voice_agent.converse(payload)

