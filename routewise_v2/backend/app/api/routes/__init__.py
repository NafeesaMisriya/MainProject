"""Versioned API v1 router."""

from fastapi import APIRouter

from app.api.routes import health

v1_router = APIRouter(prefix="/v1")
v1_router.include_router(health.router)
