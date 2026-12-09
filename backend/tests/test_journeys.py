"""Phase 5 backend tests: Journey state machine and Destination Invariant (Rule 5)."""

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

            # 6. Clear journey explicitly
            clear_res = await client.post(f"/api/v1/journeys/{jid}/clear")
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

