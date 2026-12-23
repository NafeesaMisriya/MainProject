"""Firebase RS256 ID-token verification and Guest/User principal resolution."""

from __future__ import annotations

import re
import time
from dataclasses import dataclass
from typing import Literal, Protocol

import httpx
import jwt
from cryptography import x509

from app.core.errors import UnauthorizedError

FIREBASE_CERTS_URL = (
    "https://www.googleapis.com/robot/v1/metadata/x509/securetoken@system.gserviceaccount.com"
)
_MAX_AGE_RE = re.compile(r"max-age=(\d+)", re.IGNORECASE)
_CLIENT_ID_RE = re.compile(r"^[A-Za-z0-9._-]{4,64}$")


@dataclass(frozen=True)
class AuthPrincipal:
    """Verified caller identity (authenticated Firebase user or isolated guest)."""

    user_key: str
    tier: Literal["guest", "user"]
    firebase_uid: str | None = None
    guest_client_id: str | None = None
    display_name: str | None = None

    @property
    def is_authenticated(self) -> bool:
        return self.tier == "user" and self.firebase_uid is not None


class TokenVerificationError(Exception):
    """Raised when a Bearer token is malformed, forged, expired, or invalid."""


class FirebaseTokenVerifier(Protocol):
    """Protocol for verifying Firebase ID tokens."""

    async def verify_id_token(self, token: str) -> AuthPrincipal: ...


class FirebaseRs256TokenVerifier:
    """Genuine RS256 Firebase ID-token verifier backed by Google's X.509 certificates.

    Uses PyJWT + cryptography, caches certificates per Cache-Control max-age,
    and refreshes automatically once on signing-key rotation (`kid` miss).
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
            raise TokenVerificationError("Invalid Firebase public certificate payload.")

        certs = {
            str(k): str(v) for k, v in data.items() if isinstance(k, str) and isinstance(v, str)
        }
        cache_control = resp.headers.get("cache-control", "")
        match = _MAX_AGE_RE.search(cache_control)
        max_age = int(match.group(1)) if match else 3600
        self._cached_certs = certs
        self._cache_expires_at = now + max(60, min(max_age, 86400))
        return self._cached_certs

    async def verify_id_token(self, token: str) -> AuthPrincipal:
        if not self._project_id:
            raise TokenVerificationError("Firebase project is not configured on the backend.")

        try:
            header = jwt.get_unverified_header(token)
        except jwt.PyJWTError as exc:
            raise TokenVerificationError("Malformed Bearer token header.") from exc

        if header.get("alg") != "RS256":
            raise TokenVerificationError("RS256 token signing algorithm is required.")

        kid = header.get("kid")
        if not isinstance(kid, str) or not kid.strip():
            raise TokenVerificationError("Token missing signing key ID (kid).")

        certs = await self._fetch_certs(force_refresh=False)
        cert_pem = certs.get(kid)
        if cert_pem is None:
            certs = await self._fetch_certs(force_refresh=True)
            cert_pem = certs.get(kid)
        if cert_pem is None:
            raise TokenVerificationError("Unknown Firebase signing key ID.")

        try:
            cert_obj = x509.load_pem_x509_certificate(cert_pem.encode("ascii"))
            public_key = cert_obj.public_key()
        except Exception as exc:
            raise TokenVerificationError("Failed to load Firebase public key.") from exc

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
            raise TokenVerificationError("Invalid Firebase ID token signature.") from exc

        subject = claims.get("sub")
        if not isinstance(subject, str) or not subject.strip():
            raise TokenVerificationError("Firebase ID token missing valid subject.")

        uid = subject.strip()
        raw_name = claims.get("name")
        display_name = raw_name.strip() if isinstance(raw_name, str) and raw_name.strip() else None
        return AuthPrincipal(
            user_key=f"user:{uid}",
            tier="user",
            firebase_uid=uid,
            display_name=display_name,
        )


def normalize_guest_client_id(raw_client_id: str | None) -> str:
    """Validate client-provided guest ID safely; fall back to local-guest if missing/invalid."""
    if raw_client_id is None:
        return "local-guest"
    cleaned = raw_client_id.strip()
    if _CLIENT_ID_RE.match(cleaned):
        return cleaned
    return "local-guest"


async def resolve_principal_from_headers(
    *,
    verifier: FirebaseTokenVerifier,
    authorization: str | None,
    client_id: str | None,
) -> AuthPrincipal:
    """Resolve authenticated Firebase user or isolated guest principal.

    Any malformed or invalid Bearer token raises 401 Unauthorized rather than
    silently downgrading to Guest Mode.
    """
    if authorization is not None and authorization.strip():
        parts = authorization.strip().split(" ", 1)
        if len(parts) != 2 or parts[0].lower() != "bearer" or not parts[1].strip():
            raise UnauthorizedError("Invalid Authorization header format.")
        try:
            return await verifier.verify_id_token(parts[1].strip())
        except TokenVerificationError as exc:
            raise UnauthorizedError(str(exc)) from exc

    guest_id = normalize_guest_client_id(client_id)
    return AuthPrincipal(
        user_key=f"guest:{guest_id}",
        tier="guest",
        guest_client_id=guest_id,
    )
