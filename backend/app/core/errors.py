"""Centralized FastAPI exception handlers returning typed ErrorResponse payloads."""

import logging

from fastapi import FastAPI, Request, status
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from sqlalchemy.exc import SQLAlchemyError
from starlette.exceptions import HTTPException as StarletteHTTPException

from app.schemas.common import ErrorResponse
from app.services.providers.base import (
    ProviderConfigError,
    ProviderDisabledError,
    ProviderQuotaExceededError,
    ProviderUnavailableError,
)

logger = logging.getLogger("routewise.errors")


def _error_response(
    request: Request,
    status_code: int,
    detail: str,
    reason: str,
    retry_after_seconds: int | None = None,
) -> JSONResponse:
    payload = ErrorResponse(
        detail=detail,
        reason=reason,
        retry_after_seconds=retry_after_seconds,
    )
    headers: dict[str, str] = {}
    request_id = getattr(request.state, "request_id", None)
    if request_id:
        headers["X-Request-ID"] = request_id
    if retry_after_seconds is not None:
        headers["Retry-After"] = str(retry_after_seconds)
    return JSONResponse(
        status_code=status_code,
        content=payload.model_dump(),
        headers=headers,
    )


def register_exception_handlers(app: FastAPI) -> None:
    """Attach centralized, non-leaking exception handlers to the FastAPI app."""

    @app.exception_handler(ProviderConfigError)
    async def handle_provider_config(
        request: Request, exc: ProviderConfigError
    ) -> JSONResponse:
        logger.warning(
            "Provider configuration error",
            extra={
                "request_id": getattr(request.state, "request_id", None),
                "path": request.url.path,
                "reason": "provider_not_configured",
            },
        )
        return _error_response(
            request,
            status.HTTP_503_SERVICE_UNAVAILABLE,
            "Requested location service is not configured.",
            "provider_not_configured",
        )

    @app.exception_handler(ProviderDisabledError)
    async def handle_provider_disabled(
        request: Request, exc: ProviderDisabledError
    ) -> JSONResponse:
        logger.warning(
            "Disabled provider access blocked",
            extra={
                "request_id": getattr(request.state, "request_id", None),
                "path": request.url.path,
                "reason": "provider_disabled",
            },
        )
        return _error_response(
            request,
            status.HTTP_403_FORBIDDEN,
            "Requested provider is disabled in this environment.",
            "provider_disabled",
        )

    @app.exception_handler(ProviderQuotaExceededError)
    async def handle_provider_quota(
        request: Request, exc: ProviderQuotaExceededError
    ) -> JSONResponse:
        logger.warning(
            "Provider quota exceeded",
            extra={
                "request_id": getattr(request.state, "request_id", None),
                "path": request.url.path,
                "reason": "provider_quota",
            },
        )
        return _error_response(
            request,
            status.HTTP_429_TOO_MANY_REQUESTS,
            "Provider request limit reached; try again later.",
            "provider_quota",
            retry_after_seconds=60,
        )

    @app.exception_handler(ProviderUnavailableError)
    async def handle_provider_unavailable(
        request: Request, exc: ProviderUnavailableError
    ) -> JSONResponse:
        logger.warning(
            "Upstream provider unavailable",
            extra={
                "request_id": getattr(request.state, "request_id", None),
                "path": request.url.path,
                "reason": "provider_unavailable",
            },
        )
        return _error_response(
            request,
            status.HTTP_502_BAD_GATEWAY,
            "Upstream location provider is temporarily unavailable.",
            "provider_unavailable",
        )

    @app.exception_handler(RequestValidationError)
    async def handle_validation_error(
        request: Request, exc: RequestValidationError
    ) -> JSONResponse:
        fields = [
            ".".join(str(part) for part in err.get("loc", []))
            for err in exc.errors()
        ]
        summary = ", ".join(f for f in fields if f) or "request"
        logger.info(
            "Request validation failed",
            extra={
                "request_id": getattr(request.state, "request_id", None),
                "path": request.url.path,
                "reason": "validation_error",
            },
        )
        return _error_response(
            request,
            status.HTTP_422_UNPROCESSABLE_CONTENT,
            f"Invalid request parameters ({summary}).",
            "validation_error",
        )

    @app.exception_handler(StarletteHTTPException)
    async def handle_http_exception(
        request: Request, exc: StarletteHTTPException
    ) -> JSONResponse:
        detail = exc.detail if isinstance(exc.detail, str) else "Request failed."
        return _error_response(request, exc.status_code, detail, "http_error")

    @app.exception_handler(SQLAlchemyError)
    async def handle_database_error(
        request: Request, exc: SQLAlchemyError
    ) -> JSONResponse:
        logger.error(
            "Database operation failed: %s",
            type(exc).__name__,
            extra={
                "request_id": getattr(request.state, "request_id", None),
                "path": request.url.path,
                "reason": "database_error",
            },
        )
        return _error_response(
            request,
            status.HTTP_503_SERVICE_UNAVAILABLE,
            "Database temporarily unavailable.",
            "database_error",
        )

    @app.exception_handler(Exception)
    async def handle_unexpected_error(
        request: Request, exc: Exception
    ) -> JSONResponse:
        logger.error(
            "Unhandled server error: %s",
            type(exc).__name__,
            extra={
                "request_id": getattr(request.state, "request_id", None),
                "path": request.url.path,
                "reason": "internal_error",
            },
        )
        return _error_response(
            request,
            status.HTTP_500_INTERNAL_SERVER_ERROR,
            "Internal server error.",
            "internal_error",
        )
