"""FastAPI dependency resolving the verified AuthPrincipal from request headers."""

from __future__ import annotations

from typing import Annotated

from fastapi import Header, Request

from app.core.auth import AuthPrincipal, resolve_principal_from_headers


async def get_current_principal(
    request: Request,
    authorization: Annotated[str | None, Header()] = None,
    x_routewise_client_id: Annotated[str | None, Header()] = None,
) -> AuthPrincipal:
    """Resolve authenticated Firebase user or validated Guest principal."""
    return await resolve_principal_from_headers(
        verifier=request.app.state.token_verifier,
        authorization=authorization,
        client_id=x_routewise_client_id,
    )
