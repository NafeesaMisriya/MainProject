"""API v1 router aggregating endpoint modules."""

from fastapi import APIRouter

from app.api.v1 import (
    account,
    feedback,
    geocoding,
    health,
    journeys,
    places,
    preferences,
    recommendations,
    routes,
    voice,
)

api_router = APIRouter(prefix="/api/v1")
api_router.include_router(health.router)
api_router.include_router(account.router)
api_router.include_router(preferences.router)
api_router.include_router(recommendations.router)
api_router.include_router(routes.router)
api_router.include_router(places.router)
api_router.include_router(feedback.router)
api_router.include_router(geocoding.router)
api_router.include_router(journeys.router)
api_router.include_router(voice.router)

