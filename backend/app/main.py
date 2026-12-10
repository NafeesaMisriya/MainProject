"""FastAPI application factory for RouteWise backend."""

import logging
import time
import uuid
from contextlib import asynccontextmanager

from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware

from app.api.v1.router import api_router
from app.core.auth import FirebaseRs256TokenVerifier
from app.core.budget import RequestBudgetGuard
from app.core.cache import TTLCache
from app.core.config import Settings, get_settings
from app.core.database import create_engine_and_sessionmaker
from app.core.errors import register_exception_handlers
from app.core.logging import configure_logging
from app.services.providers.registry import ProviderRegistry
from app.services.voice_agent_service import GeminiVoiceAgentService

access_logger = logging.getLogger("routewise.http")


def create_app(settings_override: Settings | None = None) -> FastAPI:
    """Create and configure a FastAPI instance for production or isolated tests."""
    settings = settings_override or get_settings()
    configure_logging(settings.log_level)

    engine, session_factory = create_engine_and_sessionmaker(
        settings.async_database_url
    )
    cache = TTLCache(
        ttl_seconds=settings.cache_ttl_seconds,
        max_entries=settings.cache_max_entries,
    )
    budget = RequestBudgetGuard(settings=settings)
    providers = ProviderRegistry.from_settings(settings=settings)

    @asynccontextmanager
    async def lifespan(_app: FastAPI):
        yield
        await engine.dispose()

    application = FastAPI(
        title=settings.app_name,
        version=settings.app_version,
        docs_url="/docs" if settings.is_dev else None,
        redoc_url="/redoc" if settings.is_dev else None,
        lifespan=lifespan,
    )

    application.state.settings = settings
    application.state.engine = engine
    application.state.session_factory = session_factory
    application.state.cache = cache
    application.state.budget = budget
    application.state.providers = providers
    application.state.voice_agent = GeminiVoiceAgentService(
        settings=settings, budget=budget
    )
    application.state.token_verifier = FirebaseRs256TokenVerifier(
        project_id=settings.firebase_project_id
    )

    application.add_middleware(
        CORSMiddleware,
        allow_origins=settings.cors_origins_list,
        allow_credentials=False,
        allow_methods=["GET", "POST", "PUT", "PATCH", "DELETE"],
        allow_headers=["*"],
    )

    @application.middleware("http")
    async def request_context_middleware(request: Request, call_next):
        request_id = str(uuid.uuid4())
        request.state.request_id = request_id
        started = time.perf_counter()
        response = await call_next(request)
        duration_ms = round((time.perf_counter() - started) * 1000.0, 2)
        response.headers["X-Request-ID"] = request_id
        access_logger.info(
            "HTTP request completed",
            extra={
                "request_id": request_id,
                "method": request.method,
                "path": request.url.path,
                "status_code": response.status_code,
                "duration_ms": duration_ms,
            },
        )
        return response

    register_exception_handlers(application)
    application.include_router(api_router)

    @application.get("/health", include_in_schema=False)
    async def root_health():
        return {"status": "ok", "api_health": "/api/v1/health"}

    return application


app = create_app()
