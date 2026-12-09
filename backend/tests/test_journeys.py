"""Phase 5 backend tests: Journey state machine and Destination Invariant (Rule 5)."""

from pathlib import Path

import httpx
from alembic import command
from alembic.config import Config
from app.core.auth import FirebaseRs256TokenVerifier
from app.main import create_app
from app.models.journey import Journey, JourneyStop
from app.models.user import User
from httpx import ASGITransport, AsyncClient
from sqlalchemy import func, select
from tests.test_account_auth import generate_test_rsa_cert, sign_firebase_jwt

BACKEND_DIR = Path(__file__).resolve().parents[1]


def _migrate_temp_db(db_file: Path) -> None:
    cfg = Config(str(BACKEND_DIR / "alembic.ini"))
    cfg.set_main_option("script_location", str(BACKEND_DIR / "migrations"))
    cfg.set_main_option("sqlalchemy.url", f"sqlite:///{db_file.as_posix()}")
    command.upgrade(cfg, "head")


async def test_journey_destination_invariant_add_reorder_complete_skip(
    tmp_path: Path, make_test_settings
) -> None:
    db_file = tmp_path / "journey_test.db"
    _migrate_temp_db(db_file)
    settings = make_test_settings(
        database_url=f"sqlite+aiosqlite:///{db_file.as_posix()}",
        places_provider="local_fixture",
        routing_provider="local_fixture",
        geocoding_provider="local_fixture",
    )
    app = create_app(settings_override=settings)
    try:
        transport = ASGITransport(app=app)
        async with AsyncClient(
            transport=transport, base_url="http://testserver"
        ) as client:
            headers = {"X-RouteWise-Client-Id": "journey-user-1"}
            origin = {"latitude": 10.06, "longitude": 76.62}
            munnar = {
                "place_id": "dest:munnar",
                "name": "Munnar",
                "location": {"latitude": 10.09, "longitude": 77.06},
            }

            # 1. Start journey to Munnar
            start_res = await client.post(
                "/api/v1/journeys",
                json={"origin": origin, "destination": munnar, "mode": "destination"},
                headers=headers,
            )
            assert start_res.status_code == 201
            data = start_res.json()
            jid = data["journey"]["journey_id"]
            assert data["journey"]["original_destination"]["place_id"] == "dest:munnar"
            assert data["journey"]["active_target"]["place_id"] == "dest:munnar"
            assert data["route"] is not None
            assert data["route"]["is_advisory"] is True
            base_dist = data["route"]["distance_meters"]

            # 2. Add intermediate stop A -> original_destination MUST NOT change (Rule 5)
            stop_a_res = await client.post(
                f"/api/v1/journeys/{jid}/stops",
                json={
                    "place_id": "stop:cafe",
                    "name": "Highway Tea Stop",
                    "location": {"latitude": 10.075, "longitude": 76.80},
                    "current_location": origin,
                },
                headers=headers,
            )
            assert stop_a_res.status_code == 200
            d2 = stop_a_res.json()
            assert d2["journey"]["original_destination"]["place_id"] == "dest:munnar"
            assert d2["journey"]["active_target"]["place_id"] == "stop:cafe"
            assert len(d2["journey"]["stops"]) == 1
            stop_a_id = d2["journey"]["stops"][0]["stop_id"]
            assert d2["route"]["distance_meters"] >= base_dist

            # 3. Add intermediate stop B and reorder [B, A]
            stop_b_res = await client.post(
                f"/api/v1/journeys/{jid}/stops",
                json={
                    "place_id": "stop:fuel",
                    "name": "NH 85 Fuel",
                    "location": {"latitude": 10.07, "longitude": 76.72},
                    "current_location": origin,
                },
                headers=headers,
            )
            assert stop_b_res.status_code == 200
            stops_after_b = stop_b_res.json()["journey"]["stops"]
            stop_b_id = next(
                s["stop_id"] for s in stops_after_b if s["place_id"] == "stop:fuel"
            )

            reorder_res = await client.post(
                f"/api/v1/journeys/{jid}/stops/reorder",
                json={"stop_ids": [stop_b_id, stop_a_id], "current_location": origin},
                headers=headers,
            )
            assert reorder_res.status_code == 200
            d3 = reorder_res.json()
            assert d3["journey"]["original_destination"]["place_id"] == "dest:munnar"
            assert d3["journey"]["active_target"]["place_id"] == "stop:fuel"

            # 4. Complete stop B -> advances active_target to stop A
            complete_res = await client.post(
                f"/api/v1/journeys/{jid}/stops/{stop_b_id}/complete",
                json={"current_location": {"latitude": 10.07, "longitude": 76.72}},
                headers=headers,
            )
            assert complete_res.status_code == 200
            d4 = complete_res.json()
            assert stop_b_id in d4["journey"]["completed_stop_ids"]
            assert d4["journey"]["active_target"]["place_id"] == "stop:cafe"
            assert d4["journey"]["original_destination"]["place_id"] == "dest:munnar"

            # 5. Skip stop A -> returns active_target to original_destination (Munnar)
            skip_res = await client.post(
                f"/api/v1/journeys/{jid}/stops/{stop_a_id}/skip",
                json={"current_location": {"latitude": 10.075, "longitude": 76.80}},
                headers=headers,
            )
            assert skip_res.status_code == 200
            d5 = skip_res.json()
            assert stop_a_id in d5["journey"]["skipped_stop_ids"]
            assert d5["journey"]["active_target"]["place_id"] == "dest:munnar"
            assert d5["journey"]["original_destination"]["place_id"] == "dest:munnar"

            # 6. Clear journey explicitly as owner
            clear_res = await client.post(
                f"/api/v1/journeys/{jid}/clear", headers=headers
            )
            assert clear_res.status_code == 200
            assert clear_res.json()["journey"]["status"] == "cleared"
            assert clear_res.json()["journey"]["active_target"] is None
    finally:
        await app.state.engine.dispose()


async def test_replace_destination_requires_confirmation_and_limited_mode_preserves_journey(
    tmp_path: Path, make_test_settings
) -> None:
    db_file = tmp_path / "journey_confirm_test.db"
    _migrate_temp_db(db_file)
    settings = make_test_settings(
        database_url=f"sqlite+aiosqlite:///{db_file.as_posix()}",
        routing_provider="ors",
        ors_api_key=None,
    )
    app = create_app(settings_override=settings)
    try:
        transport = ASGITransport(app=app)
        async with AsyncClient(
            transport=transport, base_url="http://testserver"
        ) as client:
            origin = {"latitude": 10.06, "longitude": 76.62}
            kochi = {
                "place_id": "dest:kochi",
                "name": "Kochi",
                "location": {"latitude": 9.93, "longitude": 76.26},
            }
            munnar = {
                "place_id": "dest:munnar",
                "name": "Munnar",
                "location": {"latitude": 10.09, "longitude": 77.06},
            }

            # Unconfigured ORS -> limited_mode=True, journey still created cleanly
            start_res = await client.post(
                "/api/v1/journeys",
                json={"origin": origin, "destination": kochi},
            )
            assert start_res.status_code == 201
            body = start_res.json()
            jid = body["journey"]["journey_id"]
            assert body["limited_mode"] is True
            assert body["limited_reason"] == "provider_not_configured"
            assert body["journey"]["original_destination"]["place_id"] == "dest:kochi"

            # Unconfirmed replacement MUST be rejected (Rule 5)
            unconfirmed = await client.post(
                f"/api/v1/journeys/{jid}/replace-destination",
                json={
                    "new_destination": munnar,
                    "current_location": origin,
                    "confirmed": False,
                },
            )
            assert unconfirmed.status_code == 400

            # Confirmed replacement succeeds
            confirmed = await client.post(
                f"/api/v1/journeys/{jid}/replace-destination",
                json={
                    "new_destination": munnar,
                    "current_location": origin,
                    "confirmed": True,
                },
            )
            assert confirmed.status_code == 200
            assert (
                confirmed.json()["journey"]["original_destination"]["place_id"]
                == "dest:munnar"
            )
    finally:
        await app.state.engine.dispose()


async def test_guest_journey_ownership_cross_user_isolation_and_cascade_delete(
    tmp_path: Path, make_test_settings
) -> None:
    db_file = tmp_path / "journey_guest_ownership.db"
    _migrate_temp_db(db_file)
    settings = make_test_settings(
        database_url=f"sqlite+aiosqlite:///{db_file.as_posix()}",
        places_provider="local_fixture",
        routing_provider="local_fixture",
        geocoding_provider="local_fixture",
    )
    app = create_app(settings_override=settings)
    try:
        async with AsyncClient(
            transport=ASGITransport(app=app), base_url="http://testserver"
        ) as client:
            owner_headers = {"X-RouteWise-Client-Id": "guest-owner-a"}
            other_headers = {"X-RouteWise-Client-Id": "guest-intruder-b"}
            origin = {"latitude": 10.06, "longitude": 76.62}
            munnar = {
                "place_id": "dest:munnar",
                "name": "Munnar",
                "location": {"latitude": 10.09, "longitude": 77.06},
            }

            start_res = await client.post(
                "/api/v1/journeys",
                json={"origin": origin, "destination": munnar},
                headers=owner_headers,
            )
            assert start_res.status_code == 201
            jid = start_res.json()["journey"]["journey_id"]

            stop_res = await client.post(
                f"/api/v1/journeys/{jid}/stops",
                json={
                    "place_id": "stop:tea",
                    "name": "Tea Stop",
                    "location": {"latitude": 10.075, "longitude": 76.80},
                    "current_location": origin,
                },
                headers=owner_headers,
            )
            assert stop_res.status_code == 200
            stop_id = stop_res.json()["journey"]["stops"][0]["stop_id"]

            # Owner can retrieve journey and sees it in account export
            get_owner = await client.get(
                f"/api/v1/journeys/{jid}", headers=owner_headers
            )
            assert get_owner.status_code == 200
            assert get_owner.json()["journey"]["journey_id"] == jid

            export_owner = await client.get(
                "/api/v1/account/export", headers=owner_headers
            )
            assert export_owner.status_code == 200
            assert export_owner.json()["journeys_count"] == 1

            # Verify Journey.user_id is assigned to Guest A's User.id in DB
            async with app.state.session_factory() as session:
                owner_user = (
                    await session.execute(
                        select(User).where(User.firebase_uid == "guest:guest-owner-a")
                    )
                ).scalar_one()
                db_journey = (
                    await session.execute(select(Journey).where(Journey.id == jid))
                ).scalar_one()
                assert db_journey.user_id == owner_user.id

            # Another user MUST be rejected on every journey read and mutation endpoint
            assert (
                await client.get(f"/api/v1/journeys/{jid}", headers=other_headers)
            ).status_code == 404
            assert (
                await client.post(
                    f"/api/v1/journeys/{jid}/stops",
                    json={
                        "place_id": "stop:evil",
                        "name": "Evil Stop",
                        "location": {"latitude": 10.07, "longitude": 76.70},
                        "current_location": origin,
                    },
                    headers=other_headers,
                )
            ).status_code == 404
            assert (
                await client.post(
                    f"/api/v1/journeys/{jid}/stops/{stop_id}/complete",
                    json={"current_location": origin},
                    headers=other_headers,
                )
            ).status_code == 404
            assert (
                await client.post(
                    f"/api/v1/journeys/{jid}/stops/{stop_id}/skip",
                    json={"current_location": origin},
                    headers=other_headers,
                )
            ).status_code == 404
            assert (
                await client.post(
                    f"/api/v1/journeys/{jid}/stops/reorder",
                    json={"stop_ids": [stop_id], "current_location": origin},
                    headers=other_headers,
                )
            ).status_code == 404
            assert (
                await client.post(
                    f"/api/v1/journeys/{jid}/reroute",
                    json={"current_location": origin},
                    headers=other_headers,
                )
            ).status_code == 404
            assert (
                await client.post(
                    f"/api/v1/journeys/{jid}/replace-destination",
                    json={
                        "new_destination": {
                            "place_id": "dest:other",
                            "name": "Other",
                            "location": {"latitude": 9.93, "longitude": 76.26},
                        },
                        "current_location": origin,
                        "confirmed": True,
                    },
                    headers=other_headers,
                )
            ).status_code == 404
            assert (
                await client.post(
                    f"/api/v1/journeys/{jid}/clear", headers=other_headers
                )
            ).status_code == 404

            # Owner's journey remains intact after intruder attempts
            still_ok = await client.get(
                f"/api/v1/journeys/{jid}", headers=owner_headers
            )
            assert still_ok.status_code == 200
            assert still_ok.json()["journey"]["status"] == "active"
            assert len(still_ok.json()["journey"]["stops"]) == 1

            # Deleting owner account cascades to Journey and JourneyStop
            del_res = await client.request(
                "DELETE",
                "/api/v1/account/me",
                json={"confirmed": True},
                headers=owner_headers,
            )
            assert del_res.status_code == 200
            assert del_res.json()["deleted"] is True

            assert (
                await client.get(f"/api/v1/journeys/{jid}", headers=owner_headers)
            ).status_code == 404

            async with app.state.session_factory() as session:
                assert (
                    await session.execute(select(func.count(Journey.id)))
                ).scalar_one() == 0
                assert (
                    await session.execute(select(func.count(JourneyStop.id)))
                ).scalar_one() == 0
    finally:
        await app.state.engine.dispose()


async def test_authenticated_journey_ownership_and_legacy_unowned_preservation(
    tmp_path: Path, make_test_settings
) -> None:
    db_file = tmp_path / "journey_auth_and_legacy.db"
    _migrate_temp_db(db_file)
    project_id = "routewise-journey-auth"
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
        # Seed an existing legacy unowned journey (user_id=None) directly in DB
        async with app.state.session_factory() as session:
            legacy_journey = Journey(
                user_id=None,
                mode="destination",
                original_destination_place_id="legacy:kochi",
                original_destination_name="Legacy Kochi",
                original_destination_lat=9.93,
                original_destination_lng=76.26,
                active_target_place_id="legacy:kochi",
                active_target_name="Legacy Kochi",
                status="active",
                stops=[
                    JourneyStop(
                        place_id="legacy:stop:1",
                        name="Legacy Stop",
                        latitude=10.0,
                        longitude=76.4,
                        sequence=1,
                        status="pending",
                    )
                ],
            )
            session.add(legacy_journey)
            await session.commit()
            legacy_jid = legacy_journey.id

        async with AsyncClient(
            transport=ASGITransport(app=app), base_url="http://testserver"
        ) as client:
            u1_tok = sign_firebase_jwt(
                private_key=priv_key,
                kid="kid-1",
                project_id=project_id,
                sub="uid-journey-owner-1",
                name="Meera",
            )
            u2_tok = sign_firebase_jwt(
                private_key=priv_key,
                kid="kid-1",
                project_id=project_id,
                sub="uid-journey-other-2",
                name="Arjun",
            )
            u1_headers = {"Authorization": f"Bearer {u1_tok}"}
            u2_headers = {"Authorization": f"Bearer {u2_tok}"}
            guest_headers = {"X-RouteWise-Client-Id": "some-guest"}

            origin = {"latitude": 10.06, "longitude": 76.62}
            munnar = {
                "place_id": "dest:munnar",
                "name": "Munnar",
                "location": {"latitude": 10.09, "longitude": 77.06},
            }

            # 1. Authenticated User 1 creates a journey + stop
            start_res = await client.post(
                "/api/v1/journeys",
                json={"origin": origin, "destination": munnar},
                headers=u1_headers,
            )
            assert start_res.status_code == 201
            u1_jid = start_res.json()["journey"]["journey_id"]

            stop_res = await client.post(
                f"/api/v1/journeys/{u1_jid}/stops",
                json={
                    "place_id": "stop:viewpoint",
                    "name": "Hill Viewpoint",
                    "location": {"latitude": 10.08, "longitude": 76.90},
                    "current_location": origin,
                },
                headers=u1_headers,
            )
            assert stop_res.status_code == 200

            # Verify DB ownership points to User 1's DB user ID
            async with app.state.session_factory() as session:
                u1_row = (
                    await session.execute(
                        select(User).where(User.firebase_uid == "uid-journey-owner-1")
                    )
                ).scalar_one()
                u1_j_row = (
                    await session.execute(select(Journey).where(Journey.id == u1_jid))
                ).scalar_one()
                assert u1_j_row.user_id == u1_row.id

            # 2. User 2 and Guest cannot access or modify User 1's journey
            assert (
                await client.get(f"/api/v1/journeys/{u1_jid}", headers=u2_headers)
            ).status_code == 404
            assert (
                await client.post(
                    f"/api/v1/journeys/{u1_jid}/clear", headers=u2_headers
                )
            ).status_code == 404
            assert (
                await client.get(f"/api/v1/journeys/{u1_jid}", headers=guest_headers)
            ).status_code == 404

            # Invalid Bearer token is rejected with 401
            assert (
                await client.get(
                    f"/api/v1/journeys/{u1_jid}",
                    headers={"Authorization": "Bearer forged.jwt.token"},
                )
            ).status_code == 401

            # 3. Legacy unowned journey cannot be accessed, adopted, or modified by anyone
            assert (
                await client.get(f"/api/v1/journeys/{legacy_jid}", headers=u1_headers)
            ).status_code == 404
            assert (
                await client.get(
                    f"/api/v1/journeys/{legacy_jid}", headers=guest_headers
                )
            ).status_code == 404
            assert (
                await client.post(
                    f"/api/v1/journeys/{legacy_jid}/clear", headers=u1_headers
                )
            ).status_code == 404

            # 4. User 1 deletes account -> User 1's journey & stop are cascade-deleted,
            #    while the legacy unowned journey & stop remain untouched (user_id=None).
            del_res = await client.request(
                "DELETE",
                "/api/v1/account/me",
                json={"confirmed": True},
                headers=u1_headers,
            )
            assert del_res.status_code == 200

            async with app.state.session_factory() as session:
                assert (
                    await session.execute(select(Journey).where(Journey.id == u1_jid))
                ).scalar_one_or_none() is None
                remaining_legacy = (
                    await session.execute(
                        select(Journey).where(Journey.id == legacy_jid)
                    )
                ).scalar_one()
                assert remaining_legacy.user_id is None
                assert remaining_legacy.status == "active"
                remaining_stops = (
                    await session.execute(select(JourneyStop))
                ).scalars().all()
                assert len(remaining_stops) == 1
                assert remaining_stops[0].journey_id == legacy_jid
    finally:
        await cert_client.aclose()
        await app.state.engine.dispose()

