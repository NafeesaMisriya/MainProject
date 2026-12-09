"""Phase Z8 tests: Genuine RS256 Firebase JWT verification, key rotation, guest vs user, consent, export, and deletion."""

import datetime
import time
from pathlib import Path

import httpx
import jwt
from alembic import command
from alembic.config import Config
from app.core.auth import FirebaseRs256TokenVerifier
from app.main import create_app
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.x509.oid import NameOID
from httpx import ASGITransport, AsyncClient

BACKEND_DIR = Path(__file__).resolve().parents[1]


def _migrate_temp_db(db_file: Path) -> None:
    cfg = Config(str(BACKEND_DIR / "alembic.ini"))
    cfg.set_main_option("script_location", str(BACKEND_DIR / "migrations"))
    cfg.set_main_option("sqlalchemy.url", f"sqlite:///{db_file.as_posix()}")
    command.upgrade(cfg, "head")


def generate_test_rsa_cert() -> tuple[rsa.RSAPrivateKey, str]:
    """Generate an ephemeral RSA-2048 keypair and self-signed X.509 PEM certificate for tests."""
    private_key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    subject = issuer = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "test-firebase")])
    now = datetime.datetime.now(datetime.UTC)
    cert = (
        x509.CertificateBuilder()
        .subject_name(subject)
        .issuer_name(issuer)
        .public_key(private_key.public_key())
        .serial_number(x509.random_serial_number())
        .not_valid_before(now - datetime.timedelta(minutes=5))
        .not_valid_after(now + datetime.timedelta(days=1))
        .sign(private_key, hashes.SHA256())
    )
    pem = cert.public_bytes(serialization.Encoding.PEM).decode("ascii")
    return private_key, pem


def sign_firebase_jwt(
    *,
    private_key: rsa.RSAPrivateKey,
    kid: str,
    project_id: str,
    sub: str,
    name: str = "Demo User",
    exp_offset_seconds: int = 3600,
) -> str:
    now = int(time.time())
    payload = {
        "iss": f"https://securetoken.google.com/{project_id}",
        "aud": project_id,
        "sub": sub,
        "name": name,
        "iat": now,
        "exp": now + exp_offset_seconds,
    }
    return jwt.encode(
        payload,
        private_key,
        algorithm="RS256",
        headers={"kid": kid},
    )


async def test_rs256_security_rejects_unsigned_forged_expired_wrong_project_and_handles_key_rotation(
    tmp_path: Path, make_test_settings
) -> None:
    db_file = tmp_path / "rs256_sec.db"
    _migrate_temp_db(db_file)
    project_id = "routewise-spark-test"
    key_a, cert_a = generate_test_rsa_cert()
    key_b, cert_b = generate_test_rsa_cert()
    key_forged, _ = generate_test_rsa_cert()

    cert_fetch_count = 0
    served_certs: dict[str, str] = {"kid-a": cert_a}

    def _cert_handler(req: httpx.Request) -> httpx.Response:
        nonlocal cert_fetch_count
        cert_fetch_count += 1
        return httpx.Response(
            200,
            json=dict(served_certs),
            headers={"Cache-Control": "public, max-age=3600"},
        )

    settings = make_test_settings(
        database_url=f"sqlite+aiosqlite:///{db_file.as_posix()}",
        firebase_project_id=project_id,
        privacy_policy_version="2026-01",
    )
    app = create_app(settings_override=settings)
    cert_client = httpx.AsyncClient(transport=httpx.MockTransport(_cert_handler))
    app.state.token_verifier = FirebaseRs256TokenVerifier(
        project_id=project_id, http_client=cert_client
    )

    try:
        async with AsyncClient(
            transport=ASGITransport(app=app), base_url="http://testserver"
        ) as client:
            # 1. Valid RS256 signed token -> 200 OK
            valid_tok = sign_firebase_jwt(
                private_key=key_a, kid="kid-a", project_id=project_id, sub="uid-1", name="Ananya"
            )
            ok = await client.get(
                "/api/v1/account/me",
                headers={
                    "Authorization": f"Bearer {valid_tok}",
                    # Client-supplied guest ID must NEVER override verified Firebase UID!
                    "X-RouteWise-Client-Id": "spoofed-client-id",
                },
            )
            assert ok.status_code == 200
            assert ok.json()["user_key"] == "firebase:uid-1"
            assert ok.json()["tier"] == "user"
            assert cert_fetch_count == 1

            # 2. Forged signature (signed by key_forged claiming kid-a) -> 401
            forged_tok = sign_firebase_jwt(
                private_key=key_forged, kid="kid-a", project_id=project_id, sub="uid-1"
            )
            res_forged = await client.get(
                "/api/v1/account/me",
                headers={"Authorization": f"Bearer {forged_tok}"},
            )
            assert res_forged.status_code == 401

            # 3. Unsigned alg=none token -> 401
            unsigned_tok = jwt.encode(
                {
                    "iss": f"https://securetoken.google.com/{project_id}",
                    "aud": project_id,
                    "sub": "uid-1",
                    "iat": int(time.time()),
                    "exp": int(time.time()) + 3600,
                },
                key=None,
                algorithm="none",
            )
            res_unsigned = await client.get(
                "/api/v1/account/me",
                headers={"Authorization": f"Bearer {unsigned_tok}"},
            )
            assert res_unsigned.status_code == 401

            # 4. Expired RS256 token -> 401
            expired_tok = sign_firebase_jwt(
                private_key=key_a,
                kid="kid-a",
                project_id=project_id,
                sub="uid-1",
                exp_offset_seconds=-120,
            )
            res_exp = await client.get(
                "/api/v1/account/me",
                headers={"Authorization": f"Bearer {expired_tok}"},
            )
            assert res_exp.status_code == 401

            # 5. Wrong project ID (aud/iss mismatch) -> 401
            wrong_proj_tok = sign_firebase_jwt(
                private_key=key_a,
                kid="kid-a",
                project_id="other-firebase-project",
                sub="uid-1",
            )
            res_wrong_proj = await client.get(
                "/api/v1/account/me",
                headers={"Authorization": f"Bearer {wrong_proj_tok}"},
            )
            assert res_wrong_proj.status_code == 401

            # 6. Signing-key rotation: Google rotates to kid-b; verifier refreshes certs automatically
            served_certs["kid-b"] = cert_b
            rotated_tok = sign_firebase_jwt(
                private_key=key_b, kid="kid-b", project_id=project_id, sub="uid-2", name="Rahul"
            )
            res_rotated = await client.get(
                "/api/v1/account/me",
                headers={"Authorization": f"Bearer {rotated_tok}"},
            )
            assert res_rotated.status_code == 200
            assert res_rotated.json()["user_key"] == "firebase:uid-2"
            assert cert_fetch_count == 2
    finally:
        await cert_client.aclose()
        await app.state.engine.dispose()
