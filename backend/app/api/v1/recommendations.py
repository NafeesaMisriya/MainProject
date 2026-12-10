"""Explore-mode and pagination recommendation endpoints."""

from datetime import UTC, datetime
from typing import Annotated

from fastapi import APIRouter, Header, Request
from sqlalchemy import select

from app.core.auth import AuthPrincipal, resolve_principal
from app.core.budget import (
    DEBUG_QUOTA_OVERRIDE_HEADER,
    resolve_debug_quota_override,
)
from app.models.place import RecommendationFeedback
from app.models.user import User, UserPreference
from app.schemas.preferences import DEFAULT_CATEGORIES, UserPreferencesSchema
from app.schemas.recommendation import (
    ExploreRequest,
    RecommendationFeedResponse,
    RouteRecommendationRequest,
)
from app.services.discovery_service import DiscoveryService
from app.services.ranking_service import RankingService
from app.services.recommendation_engine import (
    CONTEXT_PRESET_CATEGORIES,
    TRIP_PURPOSE_CATEGORIES,
    RecommendationEngine,
)
from app.services.route_service import RouteDiscoveryService

router = APIRouter(prefix="/recommendations", tags=["recommendations"])

AuthHeader = Annotated[str | None, Header()]
ClientIdHeader = Annotated[str | None, Header()]


async def _load_user_context(
    request: Request,
    client_key: str,
    override_prefs: UserPreferencesSchema | None,
) -> tuple[UserPreferencesSchema, set[str], dict[str, float]]:
    """Load saved preferences, dismissed place IDs, and gentle feedback category affinity."""
    session_factory = request.app.state.session_factory
    prefs = override_prefs or UserPreferencesSchema()
    dismissed: set[str] = set()
    affinity: dict[str, float] = {}

    async with session_factory() as session:
        user = (
            await session.execute(select(User).where(User.firebase_uid == client_key))
        ).scalar_one_or_none()
        if user is None:
            return prefs, dismissed, affinity

        if override_prefs is None:
            saved_pref = (
                await session.execute(
                    select(UserPreference).where(UserPreference.user_id == user.id)
                )
            ).scalar_one_or_none()
            if saved_pref is not None:
                prefs = UserPreferencesSchema(
                    categories=saved_pref.categories or list(DEFAULT_CATEGORIES),
                    preferred_radius_meters=saved_pref.preferred_radius_meters,
                    price_preference=saved_pref.price_preference,
                    dietary_preferences=saved_pref.dietary_preferences or [],
                    accessibility_needs=saved_pref.accessibility_needs or [],
                    voice_alerts_enabled=saved_pref.voice_alerts_enabled,
                    alert_frequency=saved_pref.alert_frequency,
                )

        fb_rows = (
            await session.execute(
                select(RecommendationFeedback).where(
                    RecommendationFeedback.user_id == user.id
                )
            )
        ).scalars().all()
        for row in fb_rows:
            cat = row.category.strip().lower()
            if row.action == "dismissed":
                dismissed.add(row.place_id)
                affinity[cat] = max(-0.4, affinity.get(cat, 0.0) - 0.1)
            elif row.action == "irrelevant":
                affinity[cat] = max(-0.4, affinity.get(cat, 0.0) - 0.1)
            elif row.action in {"saved", "visited", "selected"}:
                affinity[cat] = min(0.4, affinity.get(cat, 0.0) + 0.12)

    return prefs, dismissed, affinity


async def _run_explore_pipeline(
    payload: ExploreRequest,
    request: Request,
    principal: AuthPrincipal,
    debug_override_header: str | None,
) -> RecommendationFeedResponse:
    settings = request.app.state.settings
    debug_override = resolve_debug_quota_override(debug_override_header, settings)

    prefs, dismissed_ids, category_affinity = await _load_user_context(
        request=request,
        client_key=principal.db_identity_key,
        override_prefs=payload.preferences,
    )

    radius_meters = payload.radius_meters or prefs.preferred_radius_meters
    if payload.focus_category:
        search_categories = [payload.focus_category.strip().lower()]
    elif payload.trip_purpose and payload.trip_purpose.lower() in TRIP_PURPOSE_CATEGORIES:
        search_categories = list(TRIP_PURPOSE_CATEGORIES[payload.trip_purpose.lower()])
    elif (
        payload.context_preset
        and payload.context_preset.lower() in CONTEXT_PRESET_CATEGORIES
    ):
        search_categories = list(
            CONTEXT_PRESET_CATEGORIES[payload.context_preset.lower()]
        )
    elif payload.categories:
        search_categories = [
            c.strip().lower() for c in payload.categories if c and c.strip()
        ] or list(DEFAULT_CATEGORIES)
    else:
        search_categories = [
            c.strip().lower() for c in (prefs.categories or []) if c and c.strip()
        ] or list(DEFAULT_CATEGORIES)

    discovery = DiscoveryService(
        registry=request.app.state.providers,
        cache=request.app.state.cache,
        budget=request.app.state.budget,
    )
    result = await discovery.discover_nearby(
        center=payload.current_location,
        radius_meters=radius_meters,
        categories=search_categories,
        user_key=principal.user_key,
        user_tier=principal.tier,
        debug_override=debug_override,
        limit=max(payload.limit * 2, 20),
    )

    engine = RecommendationEngine()
    scored = engine.score_explore_candidates(
        candidates=result.places,
        preferences=prefs,
        radius_meters=radius_meters,
        focus_category=payload.focus_category,
        context_preset=payload.context_preset,
        trip_purpose=payload.trip_purpose,
        local_hour=payload.local_hour,
        previously_shown_ids=set(payload.previously_shown_place_ids),
        category_affinity=category_affinity,
    )

    ranker = RankingService()
    ranked = ranker.rank(
        items=scored,
        dismissed_place_ids=dismissed_ids,
        limit=payload.limit,
        enforce_diversity=payload.focus_category is None,
    )

    return RecommendationFeedResponse(
        mode="explore",
        generated_at=datetime.now(UTC),
        recommendations=ranked,
        limited_mode=result.limited_mode,
        limited_reason=result.limited_reason,
        provider_used=result.provider_used,
        attribution=result.attribution,
    )


@router.post("/explore", response_model=RecommendationFeedResponse)
async def explore_recommendations(
    payload: ExploreRequest,
    request: Request,
    authorization: AuthHeader = None,
    x_routewise_client_id: ClientIdHeader = None,
    x_routewise_debug_quota_override: str | None = Header(
        default=None, alias=DEBUG_QUOTA_OVERRIDE_HEADER
    ),
) -> RecommendationFeedResponse:
    """Proactive or focused Explore-mode recommendations around current location."""
    principal = await resolve_principal(
        request, authorization=authorization, client_id=x_routewise_client_id
    )
    return await _run_explore_pipeline(
        payload=payload,
        request=request,
        principal=principal,
        debug_override_header=x_routewise_debug_quota_override,
    )


@router.post("/more", response_model=RecommendationFeedResponse)
async def more_recommendations(
    payload: ExploreRequest,
    request: Request,
    authorization: AuthHeader = None,
    x_routewise_client_id: ClientIdHeader = None,
    x_routewise_debug_quota_override: str | None = Header(
        default=None, alias=DEBUG_QUOTA_OVERRIDE_HEADER
    ),
) -> RecommendationFeedResponse:
    """Return additional ranked options using the same engine with repetition control."""
    principal = await resolve_principal(
        request, authorization=authorization, client_id=x_routewise_client_id
    )
    return await _run_explore_pipeline(
        payload=payload,
        request=request,
        principal=principal,
        debug_override_header=x_routewise_debug_quota_override,
    )


@router.post("/route", response_model=RecommendationFeedResponse)
async def route_recommendations(
    payload: RouteRecommendationRequest,
    request: Request,
    authorization: AuthHeader = None,
    x_routewise_client_id: ClientIdHeader = None,
    x_routewise_debug_quota_override: str | None = Header(
        default=None, alias=DEBUG_QUOTA_OVERRIDE_HEADER
    ),
) -> RecommendationFeedResponse:
    """Destination-mode route computation + corridor POI discovery + detour-aware ranking."""
    settings = request.app.state.settings
    principal = await resolve_principal(
        request, authorization=authorization, client_id=x_routewise_client_id
    )
    debug_override = resolve_debug_quota_override(
        x_routewise_debug_quota_override, settings
    )

    prefs, dismissed_ids, category_affinity = await _load_user_context(
        request=request,
        client_key=principal.db_identity_key,
        override_prefs=payload.preferences,
    )

    if payload.focus_category:
        search_categories = [payload.focus_category.strip().lower()]
    elif payload.trip_purpose and payload.trip_purpose.lower() in TRIP_PURPOSE_CATEGORIES:
        search_categories = list(TRIP_PURPOSE_CATEGORIES[payload.trip_purpose.lower()])
    elif payload.categories:
        search_categories = [
            c.strip().lower() for c in payload.categories if c and c.strip()
        ] or list(DEFAULT_CATEGORIES)
    else:
        search_categories = [
            c.strip().lower() for c in (prefs.categories or []) if c and c.strip()
        ] or list(DEFAULT_CATEGORIES)

    route_service = RouteDiscoveryService(
        registry=request.app.state.providers,
        cache=request.app.state.cache,
        budget=request.app.state.budget,
    )
    corridor = await route_service.discover_along_route(
        origin=payload.current_location,
        destination=payload.destination,
        categories=search_categories,
        user_key=principal.user_key,
        user_tier=principal.tier,
        debug_override=debug_override,
        route_geometry=payload.route_geometry,
        route_id=payload.route_id,
        exclude_passed=payload.exclude_passed,
        corridor_radius_meters=prefs.preferred_radius_meters,
    )

    engine = RecommendationEngine()
    scored = engine.score_route_candidates(
        candidates=corridor.places,
        preferences=prefs,
        max_detour_minutes=payload.max_detour_minutes,
        detours=corridor.detours,
        corridor_distances=corridor.corridor_distances,
        along_route_distances=corridor.along_route_distances,
        focus_category=payload.focus_category,
        trip_purpose=payload.trip_purpose,
        local_hour=payload.local_hour,
        previously_shown_ids=set(payload.previously_shown_place_ids),
        category_affinity=category_affinity,
    )

    ranked = RankingService().rank(
        items=scored,
        dismissed_place_ids=dismissed_ids,
        limit=payload.limit,
        enforce_diversity=payload.focus_category is None,
    )

    return RecommendationFeedResponse(
        mode="destination",
        generated_at=datetime.now(UTC),
        recommendations=ranked,
        route=corridor.route,
        limited_mode=corridor.limited_mode,
        limited_reason=corridor.limited_reason,
        provider_used=corridor.provider_used,
        attribution=corridor.attribution,
    )

