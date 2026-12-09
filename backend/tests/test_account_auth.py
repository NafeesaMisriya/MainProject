"""Phase Z8 tests: Firebase Spark auth verification, guest mode, consent, data export, and deletion."""

import base64
import json
import time
from pathlib import Path

from alembic import command
from alembic.config import Config
from app.main import create_app
from httpx import ASGITransport, AsyncClient

BACKEND_DIR = Path(__file__).resolve().parents[1]


def _migrate_temp_db(db_file: Path) -> None:
    cfg = Config(str(BACKEND_DIR / "alembic.ini"))
    cfg.set_main_option("script_location", str(BACKEND_DIR / "migrations"))
    cfg.set_main_option("sqlalchemy.url", f"sqlite:///{db_file.as_posix()}")
    command.upgrade(cfg, "head")


def _make_test_jwt(
    *,
    project_id: str,
    sub: str,
    name: str = "Demo User",
    exp_offset_seconds: int = 3600,
) -> str:
    header = base64.urlsafe_b64encode(
        json.dumps({"alg": "RS256", "typ": "JWT"}).encode()
    ).decode().rstrip("=")
    payload = base64.urlsafe_b64encode(
        json.dumps(
            {
                "iss": f"https://securetoken.google.com/{project_id}",
                "aud": project_id,
                "sub": sub,
                "name": name,
                "exp": int(time.time()) + exp_offset_seconds,
            }
        ).encode()
    ).decode().rstrip("=")
    return f"{header}.{payload}.sig"


async def test_auth_guest_vs_user_consent_export_and_cascading_delete(
    tmp_path: Path, make_test_settings
) -> None:
    db_file = tmp_path / "account_z8.db"
    _migrate_temp_db(db_file)
    settings = make_test_settings(
        database_url=f"sqlite+aiosqlite:///{db_file.as_posix()}",
        firebase_project_id="routewise-spark-test",
        privacy_policy_version="2026-01",
    )
    app = create_app(settings_override=settings)
    try:
        transport = ASGITransport(app=app)
        async with AsyncClient(
            transport=transport, base_url="http://testserver"
        ) as client:
            # 1. Guest mode receives tighter guest quotas
            guest_me = await client.get(
                "/api/v1/account/me",
                headers={"X-RouteWise-Client-Id": "guest-abc"},
            )
            assert guest_me.status_code == 200
            g = guest_me.json()
            assert g["tier"] == "guest"
            assert g["is_authenticated"] is False
            assert g["quotas"]["daily_explore_limit"] == settings.guest_daily_explore_limit

            # 2. Invalid/expired Bearer token rejected with 401
            expired_tok = _make_test_jwt(
                project_id="routewise-spark-test",
                sub="uid-123",
                exp_offset_seconds=-60,
            )
            bad_res = await client.get(
                "/api/v1/account/me",
                headers={"Authorization": f"Bearer {expired_tok}"},
            )
            assert bad_res.status_code == 401

            # 3. Valid Firebase ID token resolves authenticated user with higher quotas
            valid_tok = _make_test_jwt(
                project_id="routewise-spark-test",
                sub="uid-123",
                name="Ananya",
            )
            auth_headers = {"Authorization": f"Bearer {valid_tok}"}
            user_me = await client.get("/api/v1/account/me", headers=auth_headers)
            assert user_me.status_code == 200
            u = user_me.json()
            assert u["tier"] == "user"
            assert u["is_authenticated"] is True
            assert u["display_name"] == "Ananya"
            assert u["consent_accepted"] is False
            assert u["quotas"]["daily_explore_limit"] == settings.user_daily_explore_limit

            # 4. Record consent
            consent_res = await client.post(
                "/api/v1/consent",
                json={"policy_version": "2026-01"},
                headers=auth_headers,
            )
            assert consent_res.status_code == 200
            assert consent_res.json()["accepted"] is True

            # 5. Export user data -> includes consent & confirms NO location history stored
            export_res = await client.get("/api/v1/account/export", headers=auth_headers)
            assert export_res.status_code == 200
            exported = export_res.json()
            assert exported["location_history_stored"] is False
            assert exported["tier"] == "user"
            assert len(exported["consents"]) == 1
            assert exported["consents"][0]["policy_version"] == "2026-01"

            # 6. Delete account requires confirmed=True
            unconfirmed_del = await client.request(
                "DELETE",
                "/api/v1/account/me",
                json={"confirmed": False},
                headers=auth_headers,
            )
            assert unconfirmed_del.status_code == 400

            confirmed_del = await client.request(
                "DELETE",
                "/api/v1/account/me",
                json={"confirmed": True},
                headers=auth_headers,
            )
            assert confirmed_del.status_code == 200
            assert confirmed_del.json()["deleted"] is True

            # 7. After deletion, consent records are cascaded & gone
            after_consent = await client.get("/api/v1/consent", headers=auth_headers)
            assert after_consent.status_code == 200
            assert after_consent.json()["accepted"] is False
    finally:
        await app.state.engine.dispose()

