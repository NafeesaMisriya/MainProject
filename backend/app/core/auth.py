"""Firebase Spark RS256 ID token verification & Guest/User principal resolution (Phase Z8)."""

from __future__ import annotations

import re
import time
from dataclasses import dataclass
from typing import Literal, Protocol

import httpx
import jwt
from cryptography import x509
from fastapi import HTTPException, Request, status

FIREBASE_CERTS_URL = (
    "https://www.googleapis.com/robot/v1/metadata/x509/"
    "securetoken@system.gserviceaccount.com"
)
_MAX_AGE_RE = re.compile(r"max-age=(\d+)", re.IGNORECASE)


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

    @property
    def db_identity_key(self) -> str:
        """Canonical identity key stored in `users.firebase_uid`."""
        return self.firebase_uid if self.firebase_uid else self.user_key


class TokenVerificationError(Exception):
    """Raised when a Bearer token is unsigned, forged, expired, or invalid."""


class FirebaseTokenVerifier(Protocol):
    """Protocol for verifying Firebase ID tokens."""

    async def verify_id_token(self, token: str) -> AuthPrincipal: ...


class FirebaseRs256TokenVerifier:
    """Genuine RS256 Firebase ID token verifier using Google's public X.509 certificates.

    Uses `PyJWT` + `cryptography` (no manual cryptography), respects Google's
    `Cache-Control: max-age` header, and automatically refreshes certificates
    on signing-key rotation (`kid` miss).
    """

    def __init__(
        self,
        project_id: str | None,
        *,
        certs_url: str = FIREBASE_CERTS_URL,
        http_client: httpx.AsyncClient | None = None,
        timeout_seconds: float = 5.0,
    ) -> None:
        self._project_id = project_id.strip() if project_id else None
        self._certs_url = certs_url
        self._http_client = http_client
        self._timeout_seconds = timeout_seconds
        self._cached_certs: dict[str, str] = {}
        self._cache_expires_at: float = 0.0

    async def _fetch_certs(self, *, force_refresh: bool = False) -> dict[str, str]:
        now = time.monotonic()
        if not force_refresh and self._cached_certs and now < self._cache_expires_at:
            return self._cached_certs

        try:
            if self._http_client is not None:
                resp = await self._http_client.get(self._certs_url)
            else:
                async with httpx.AsyncClient(timeout=self._timeout_seconds) as client:
                    resp = await client.get(self._certs_url)
            resp.raise_for_status()
            data = resp.json()
        except Exception as exc:
            raise TokenVerificationError(
                "Unable to fetch Firebase public signing certificates."
            ) from exc

        if not isinstance(data, dict) or not data:
            raise TokenVerificationError(
                "Invalid Firebase public certificate response."
            )

        certs = {
            str(k): str(v)
            for k, v in data.items()
            if isinstance(k, str) and isinstance(v, str)
        }
        cache_control = resp.headers.get("cache-control", "")
        match = _MAX_AGE_RE.search(cache_control)
        max_age = int(match.group(1)) if match else 3600
        self._cached_certs = certs
        self._cache_expires_at = now + max(60, min(max_age, 86400))
        return self._cached_certs

    async def verify_id_token(self, token: str) -> AuthPrincipal:
        if not self._project_id:
            raise TokenVerificationError(
                "Firebase project is not configured on the backend."
            )

        try:
            header = jwt.get_unverified_header(token)
        except jwt.PyJWTError as exc:
            raise TokenVerificationError("Malformed Bearer token header.") from exc

        alg = header.get("alg")
        if alg != "RS256":
            raise TokenVerificationError(
                "Unsupported token signing algorithm; RS256 required."
            )

        kid = header.get("kid")
        if not isinstance(kid, str) or not kid.strip():
            raise TokenVerificationError("Token missing signing key ID (kid).")

        certs = await self._fetch_certs(force_refresh=False)
        cert_pem = certs.get(kid)
        if cert_pem is None:
            # Key rotation support: refresh public certificates once on kid miss.
            certs = await self._fetch_certs(force_refresh=True)
            cert_pem = certs.get(kid)
        if cert_pem is None:
            raise TokenVerificationError("Unknown Firebase signing key ID.")

        try:
            cert_obj = x509.load_pem_x509_certificate(cert_pem.encode("ascii"))
            public_key = cert_obj.public_key()
        except Exception as exc:
            raise TokenVerificationError(
                "Failed to load Firebase public signing key."
            ) from exc

        expected_issuer = f"https://securetoken.google.com/{self._project_id}"
        try:
            claims = jwt.decode(
                token,
                key=public_key,  # type: ignore[arg-type]
                algorithms=["RS256"],
                audience=self._project_id,
                issuer=expected_issuer,
                options={"require": ["exp", "iat", "sub", "aud", "iss"]},
            )
        except jwt.ExpiredSignatureError as exc:
            raise TokenVerificationError("Firebase ID token has expired.") from exc
        except jwt.InvalidAudienceError as exc:
            raise TokenVerificationError("Firebase ID token audience mismatch.") from exc
        except jwt.InvalidIssuerError as exc:
            raise TokenVerificationError("Firebase ID token issuer mismatch.") from exc
        except jwt.PyJWTError as exc:
            raise TokenVerificationError(
                "Firebase ID token signature verification failed."
            ) from exc

        sub = claims.get("sub")
        if not isinstance(sub, str) or not sub.strip() or len(sub) > 128:
            raise TokenVerificationError("Firebase ID token missing valid subject.")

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
    """Resolve authenticated Firebase user or fall back to Guest mode.

    Never trusts client-provided user IDs or tiers when a Bearer token is supplied.
    """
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
