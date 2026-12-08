"""API v1 router aggregating endpoint modules."""

from fastapi import APIRouter

from app.api.v1 import health, preferences

api_router = APIRouter(prefix="/api/v1")
api_router.include_router(health.router)
api_router.include_router(preferences.router)

