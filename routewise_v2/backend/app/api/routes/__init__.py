"""Versioned API router (`/v1`)."""

from fastapi import APIRouter

from app.api.routes import health, journeys, places, preferences, recommendations, routes

v1_router = APIRouter(prefix="/v1")
v1_router.include_router(health.router)
v1_router.include_router(preferences.router)
v1_router.include_router(places.router)
v1_router.include_router(routes.router)
v1_router.include_router(recommendations.router)
v1_router.include_router(journeys.router)
