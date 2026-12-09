"""Phase Z8 tests: Cross-device sync, guest-to-account migration, account switch, and zero-orphan deletion."""

from pathlib import Path

import httpx
from alembic import command
from alembic.config import Config
from app.core.auth import FirebaseRs256TokenVerifier
from app.main import create_app
from app.models.journey import Journey, JourneyStop
from app.models.place import RecommendationFeedback, SavedPlace
from app.models.user import ConsentRecord, User, UserPreference
from httpx import ASGITransport, AsyncClient
from sqlalchemy import func, select
from tests.test_account_auth import generate_test_rsa_cert, sign_firebase_jwt

BACKEND_DIR = Path(__file__).resolve().parents[1]


def _migrate_temp_db(db_file: Path) -> None:
    cfg = Config(str(BACKEND_DIR / "alembic.ini"))
    cfg.set_main_option("script_location", str(BACKEND_DIR / "migrations"))
    cfg.set_main_option("sqlalchemy.url", f"sqlite:///{db_file.as_posix()}")
    command.upgrade(cfg, "head")


async def test_cross_device_sync_guest_migration_account_switch_and_zero_orphan_delete(
    tmp_path: Path, make_test_settings
) -> None:
    db_file = tmp_path / "sync_z8.db"
    _migrate_temp_db(db_file)
    project_id = "routewise-spark-sync"
    priv_key, cert_pem = generate_test_rsa_cert()

    cert_client = httpx.AsyncClient(
        transport=httpx.MockTransport(
            lambda _r: httpx.Response(200, json={"kid-1": cert_pem})
        )
    )
    settings = make_test_settings(
        database_url=f"sqlite+aiosqlite:///{db_file.as_posix()}",
        firebase_project_id=project_id,
        places_provider="local_fixture",
        routing_provider="local_fixture",
        geocoding_provider="local_fixture",
    )
    app = create_app(settings_override=settings)
    app.state.token_verifier = FirebaseRs256TokenVerifier(
        project_id=project_id, http_client=cert_client
    )

    try:
        async with AsyncClient(
            transport=ASGITransport(app=app), base_url="http://testserver"
        ) as client:
            # --- 1. Guest on Device A saves preferences, a saved place, and consent ---
            guest_a_headers = {"X-RouteWise-Client-Id": "device-a-guest"}
            await client.put(
                "/api/v1/preferences",
                json={
                    "categories": ["cafe", "scenic"],
                    "preferred_radius_meters": 5000,
                    "voice_alerts_enabled": False,
                },
                headers=guest_a_headers,
            )
            await client.post(
                "/api/v1/feedback/recommendations",
                json={
                    "place_id": "geo:cafe-kothamangalam",
                    "category": "cafe",
                    "action": "saved",
                    "collection": "want_to_try",
                    "user_note": "Great filter coffee",
                },
                headers=guest_a_headers,
            )
            await client.post(
                "/api/v1/consent",
                json={"policy_version": "2026-01"},
                headers=guest_a_headers,
            )

            # --- 2. User 1 signs in on Device A and migrates guest data (idempotent, no duplicates) ---
            user1_tok = sign_firebase_jwt(
                private_key=priv_key, kid="kid-1", project_id=project_id, sub="uid-user-1", name="Ananya"
            )
            dev_a_user1 = {
                "Authorization": f"Bearer {user1_tok}",
                "X-RouteWise-Client-Id": "device-a-guest",
            }
            mig1 = await client.post(
                "/api/v1/account/migrate-guest",
                json={"guest_client_id": "device-a-guest"},
                headers=dev_a_user1,
            )
            assert mig1.status_code == 200
            m1 = mig1.json()
            assert m1["migrated"] is True
            assert m1["preferences_adopted"] is True
            assert m1["saved_places_merged"] == 1
            assert m1["guest_removed"] is True

            # Calling migrate-guest a second time creates ZERO duplicates
            mig2 = await client.post(
                "/api/v1/account/migrate-guest",
                json={"guest_client_id": "device-a-guest"},
                headers=dev_a_user1,
            )
            assert mig2.status_code == 200
            assert mig2.json()["saved_places_merged"] == 0

            # --- 3. User 1 signs in on Device B (different client ID) and sees all synced data ---
            dev_b_user1 = {
                "Authorization": f"Bearer {user1_tok}",
                "X-RouteWise-Client-Id": "device-b-fresh",
            }
            prefs_b = await client.get("/api/v1/preferences", headers=dev_b_user1)
            assert prefs_b.status_code == 200
            assert prefs_b.json()["categories"] == ["cafe", "scenic"]
            assert prefs_b.json()["preferred_radius_meters"] == 5000
            assert prefs_b.json()["voice_alerts_enabled"] is False

            saved_b = await client.get("/api/v1/saved-places", headers=dev_b_user1)
            assert saved_b.status_code == 200
            assert len(saved_b.json()) == 1
            assert saved_b.json()[0]["place_id"] == "geo:cafe-kothamangalam"
            assert saved_b.json()[0]["collection"] == "want_to_try"

            # Export on Device B includes saved places, consents, feedback, and location_history_stored=False
            export_b = await client.get("/api/v1/account/export", headers=dev_b_user1)
            assert export_b.status_code == 200
            exp = export_b.json()
            assert exp["location_history_stored"] is False
            assert len(exp["saved_places"]) == 1
            assert exp["feedback_count"] == 1
            assert len(exp["consents"]) == 1

            # --- 4. Device B updates preferences -> Device A fetches and sees updated server state ---
            await client.put(
                "/api/v1/preferences",
                json={"categories": ["fuel", "restaurant"], "preferred_radius_meters": 8000},
                headers=dev_b_user1,
            )
            prefs_a_after = await client.get("/api/v1/preferences", headers=dev_a_user1)
            assert prefs_a_after.json()["categories"] == ["fuel", "restaurant"]
            assert prefs_a_after.json()["preferred_radius_meters"] == 8000

            # --- 5. Account switch: User 2 signs in on Device B -> completely isolated ---
            user2_tok = sign_firebase_jwt(
                private_key=priv_key, kid="kid-1", project_id=project_id, sub="uid-user-2", name="Rahul"
            )
            dev_b_user2 = {
                "Authorization": f"Bearer {user2_tok}",
                "X-RouteWise-Client-Id": "device-b-fresh",
            }
            saved_u2 = await client.get("/api/v1/saved-places", headers=dev_b_user2)
            assert saved_u2.status_code == 200
            assert saved_u2.json() == []

            # --- 6. User 1 deletes account -> ZERO orphaned rows in SQLite ---
            del_res = await client.request(
                "DELETE",
                "/api/v1/account/me",
                json={"confirmed": True},
                headers=dev_a_user1,
            )
            assert del_res.status_code == 200
            assert del_res.json()["deleted"] is True

            async with app.state.session_factory() as session:
                u1_count = (
                    await session.execute(
                        select(func.count(User.id)).where(User.firebase_uid == "uid-user-1")
                    )
                ).scalar_one()
                assert u1_count == 0
                assert (await session.execute(select(func.count(UserPreference.id)))).scalar_one() == 0
                assert (await session.execute(select(func.count(SavedPlace.id)))).scalar_one() == 0
                assert (await session.execute(select(func.count(RecommendationFeedback.id)))).scalar_one() == 0
                assert (await session.execute(select(func.count(ConsentRecord.id)))).scalar_one() == 0
                assert (await session.execute(select(func.count(Journey.id)))).scalar_one() == 0
                assert (await session.execute(select(func.count(JourneyStop.id)))).scalar_one() == 0
    finally:
        await cert_client.aclose()
        await app.state.engine.dispose()
