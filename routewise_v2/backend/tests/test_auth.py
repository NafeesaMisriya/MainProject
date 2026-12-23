"""Security tests for Firebase RS256 token verification, rotation, and Guest isolation."""

from __future__ import annotations

from datetime import UTC, datetime, timedelta

import httpx
import jwt
import pytest
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.x509.oid import NameOID

from app.core.auth import (
    FirebaseRs256TokenVerifier,
    TokenVerificationError,
    resolve_principal_from_headers,
)
from app.core.errors import UnauthorizedError


def _generate_rsa_cert_and_key() -> tuple[rsa.RSAPrivateKey, str]:
    private_key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    subject = issuer = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "test-firebase")])
    now = datetime.now(UTC)
    cert = (
        x509.CertificateBuilder()
        .subject_name(subject)
        .issuer_name(issuer)
        .public_key(private_key.public_key())
        .serial_number(x509.random_serial_number())
        .not_valid_before(now - timedelta(minutes=5))
        .not_valid_after(now + timedelta(days=1))
        .sign(private_key, hashes.SHA256())
    )
    cert_pem = cert.public_bytes(serialization.Encoding.PEM).decode("ascii")
    return private_key, cert_pem


def _sign_token(
    private_key: rsa.RSAPrivateKey,
    *,
    kid: str,
    project_id: str,
    sub: str = "firebase-user-123",
    exp_delta_seconds: int = 3600,
    issuer_override: str | None = None,
) -> str:
    now = datetime.now(UTC)
    payload = {
        "sub": sub,
        "aud": project_id,
        "iss": issuer_override or f"https://securetoken.google.com/{project_id}",
        "iat": int(now.timestamp()),
        "exp": int((now + timedelta(seconds=exp_delta_seconds)).timestamp()),
        "name": "RouteWise Tester",
    }
    return jwt.encode(payload, private_key, algorithm="RS256", headers={"kid": kid})


@pytest.mark.asyncio
async def test_valid_rs256_token_and_key_rotation() -> None:
    key1, cert1 = _generate_rsa_cert_and_key()
    key2, cert2 = _generate_rsa_cert_and_key()
    calls = 0

    def handler(request: httpx.Request) -> httpx.Response:
        nonlocal calls
        calls += 1
        certs = {"kid-1": cert1} if calls == 1 else {"kid-1": cert1, "kid-2": cert2}
        return httpx.Response(200, json=certs, headers={"Cache-Control": "public, max-age=3600"})

    async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as client:
        verifier = FirebaseRs256TokenVerifier("routewise-proj", http_client=client)

        token1 = _sign_token(key1, kid="kid-1", project_id="routewise-proj")
        principal1 = await verifier.verify_id_token(token1)
        assert principal1.is_authenticated is True
        assert principal1.firebase_uid == "firebase-user-123"
        assert principal1.user_key == "user:firebase-user-123"
        assert calls == 1

        # Cached cert reused for second token signed by kid-1
        await verifier.verify_id_token(token1)
        assert calls == 1

        # Signing key rotation (kid-2) triggers exactly one forced cert refresh
        token2 = _sign_token(key2, kid="kid-2", project_id="routewise-proj", sub="uid-2")
        principal2 = await verifier.verify_id_token(token2)
        assert principal2.firebase_uid == "uid-2"
        assert calls == 2


@pytest.mark.asyncio
async def test_rejects_expired_wrong_audience_wrong_issuer_and_forged_tokens() -> None:
    good_key, good_cert = _generate_rsa_cert_and_key()
    attacker_key, _ = _generate_rsa_cert_and_key()

    def handler(_request: httpx.Request) -> httpx.Response:
        return httpx.Response(200, json={"kid-1": good_cert})

    async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as client:
        verifier = FirebaseRs256TokenVerifier("routewise-proj", http_client=client)

        expired = _sign_token(
            good_key, kid="kid-1", project_id="routewise-proj", exp_delta_seconds=-60
        )
        with pytest.raises(TokenVerificationError, match="expired"):
            await verifier.verify_id_token(expired)

        wrong_aud = _sign_token(
            good_key,
            kid="kid-1",
            project_id="other-project",
            issuer_override="https://securetoken.google.com/routewise-proj",
        )
        with pytest.raises(TokenVerificationError, match="audience"):
            await verifier.verify_id_token(wrong_aud)

        wrong_iss = _sign_token(
            good_key,
            kid="kid-1",
            project_id="routewise-proj",
            issuer_override="https://evil.example/routewise-proj",
        )
        with pytest.raises(TokenVerificationError, match="issuer"):
            await verifier.verify_id_token(wrong_iss)

        forged = _sign_token(attacker_key, kid="kid-1", project_id="routewise-proj")
        with pytest.raises(TokenVerificationError, match="signature"):
            await verifier.verify_id_token(forged)


@pytest.mark.asyncio
async def test_guest_isolation_and_invalid_bearer_never_downgrades() -> None:
    good_key, good_cert = _generate_rsa_cert_and_key()

    def handler(_request: httpx.Request) -> httpx.Response:
        return httpx.Response(200, json={"kid-1": good_cert})

    async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as client:
        verifier = FirebaseRs256TokenVerifier("routewise-proj", http_client=client)

        guest_a = await resolve_principal_from_headers(
            verifier=verifier, authorization=None, client_id="device-alpha-01"
        )
        guest_b = await resolve_principal_from_headers(
            verifier=verifier, authorization=None, client_id="device-beta-02"
        )
        assert guest_a.tier == "guest"
        assert guest_a.guest_client_id == "device-alpha-01"
        assert guest_a.user_key != guest_b.user_key

        # Malicious/invalid client ID falls back cleanly to local-guest
        bad_guest = await resolve_principal_from_headers(
            verifier=verifier, authorization=None, client_id="bad id!!/../../etc"
        )
        assert bad_guest.guest_client_id == "local-guest"

        # Invalid Bearer token must raise 401, NEVER silently become guest
        with pytest.raises(UnauthorizedError):
            await resolve_principal_from_headers(
                verifier=verifier,
                authorization="Bearer not-a-real-jwt",
                client_id="device-alpha-01",
            )

        # Valid Bearer ignores client_id header completely
        valid_token = _sign_token(good_key, kid="kid-1", project_id="routewise-proj")
        authed = await resolve_principal_from_headers(
            verifier=verifier,
            authorization=f"Bearer {valid_token}",
            client_id="spoofed-client-id",
        )
        assert authed.is_authenticated is True
        assert authed.firebase_uid == "firebase-user-123"
        assert authed.guest_client_id is None
