"""Firebase Spark ID token verification & Guest/User principal resolution (Phase Z8)."""

from __future__ import annotations

import base64
import json
import time
from dataclasses import dataclass
from typing import Literal, Protocol

from fastapi import HTTPException, Request, status


@dataclass(frozen=True)
class AuthPrincipal:
    """Resolved caller identity (verified Firebase user or local guest)."""

    user_key: str
    tier: Literal["guest", "user"]
    firebase_uid: str | None = None
    display_name: str | None = None

    @property
    def is_authenticated(self) -> bool:
        return self.tier == "user" and self.firebase_uid is not None


class TokenVerificationError(Exception):
    """Raised when a Bearer token is malformed, expired, or fails verification."""


class FirebaseTokenVerifier(Protocol):
    """Protocol for verifying Firebase ID tokens (injectable in tests)."""

    async def verify_id_token(self, token: str) -> AuthPrincipal: ...


class DefaultFirebaseTokenVerifier:
    """Validates Firebase ID token structure & claims (iss/aud/exp/sub).

    In production with `FIREBASE_PROJECT_ID` configured, plug in cryptographic
    RS256 verification via Google's public JWKS/certs or `firebase-admin`.
    """

    def __init__(self, project_id: str | None) -> None:
        self._project_id = project_id

    async def verify_id_token(self, token: str) -> AuthPrincipal:
        if not self._project_id:
            raise TokenVerificationError(
                "Firebase project is not configured on the backend."
            )
        parts = token.split(".")
        if len(parts) != 3:
            raise TokenVerificationError("Malformed Bearer token.")
        try:
            padded = parts[1] + "=" * (-len(parts[1]) % 4)
            claims = json.loads(base64.urlsafe_b64decode(padded.encode("ascii")))
        except Exception as exc:
            raise TokenVerificationError("Invalid token payload.") from exc

        expected_iss = f"https://securetoken.google.com/{self._project_id}"
        if claims.get("iss") != expected_iss or claims.get("aud") != self._project_id:
            raise TokenVerificationError("Token issuer or audience mismatch.")

        exp = claims.get("exp")
        if not isinstance(exp, (int, float)) or exp <= time.time():
            raise TokenVerificationError("Token has expired.")

        sub = claims.get("sub")
        if not isinstance(sub, str) or not sub.strip():
            raise TokenVerificationError("Token missing subject.")

        name = claims.get("name")
        return AuthPrincipal(
            user_key=f"firebase:{sub}",
            tier="user",
            firebase_uid=sub,
            display_name=name if isinstance(name, str) else None,
        )


def _sanitize_client_id(client_id: str | None) -> str:
    if not client_id:
        return "local-guest"
    cleaned = client_id.strip()[:120]
    return cleaned or "local-guest"


async def resolve_principal(
    request: Request,
    authorization: str | None = None,
    client_id: str | None = None,
) -> AuthPrincipal:
    """Resolve authenticated Firebase user or fall back to Guest mode."""
    if authorization and authorization.lower().startswith("bearer "):
        token = authorization[7:].strip()
        if not token:
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail="Empty Bearer token.",
            )
        verifier: FirebaseTokenVerifier = request.app.state.token_verifier
        try:
            return await verifier.verify_id_token(token)
        except TokenVerificationError as exc:
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail=str(exc),
            ) from exc

    guest_id = _sanitize_client_id(client_id)
    return AuthPrincipal(
        user_key=f"guest:{guest_id}",
        tier="guest",
        firebase_uid=None,
        display_name="Guest",
    )

