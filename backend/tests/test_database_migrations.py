"""Tests for Alembic migrations and SQLite foreign-key cascade behavior."""

from pathlib import Path

from alembic import command
from alembic.config import Config
from app.core.database import create_engine_and_sessionmaker
from app.models import Journey, JourneyStop, User, UserPreference
from sqlalchemy import inspect, select

BACKEND_DIR = Path(__file__).resolve().parents[1]


async def test_alembic_upgrade_creates_tables_and_cascades_deletes(
    tmp_path: Path,
) -> None:
    db_file = tmp_path / "migrated.db"
    sync_url = f"sqlite:///{db_file.as_posix()}"
    async_url = f"sqlite+aiosqlite:///{db_file.as_posix()}"

    alembic_cfg = Config(str(BACKEND_DIR / "alembic.ini"))
    alembic_cfg.set_main_option("script_location", str(BACKEND_DIR / "migrations"))
    alembic_cfg.set_main_option("sqlalchemy.url", sync_url)
    command.upgrade(alembic_cfg, "head")

    engine, session_factory = create_engine_and_sessionmaker(async_url)
    try:
        async with engine.begin() as conn:
            table_names = await conn.run_sync(
                lambda sync_conn: set(inspect(sync_conn).get_table_names())
            )
        expected = {
            "users",
            "user_preferences",
            "consent_records",
            "saved_places",
            "recommendation_feedback",
            "recommendation_impressions",
            "journeys",
            "journey_stops",
            "usage_counters",
        }
        assert expected.issubset(table_names)

        async with session_factory() as session:
            user = User(tier="guest")
            pref = UserPreference(user=user, categories=["cafe"], preferred_radius_meters=3000)
            session.add_all([user, pref])
            await session.flush()
            assert user.id is not None

            journey = Journey(
                user_id=user.id,
                mode="destination",
                original_destination_place_id="dest-1",
                original_destination_name="Test Destination",
                original_destination_lat=10.0,
                original_destination_lng=76.0,
                stops=[
                    JourneyStop(
                        place_id="stop-1",
                        name="Test Stop",
                        latitude=10.01,
                        longitude=76.01,
                        sequence=1,
                    )
                ],
            )
            session.add(journey)
            await session.commit()

            await session.delete(user)
            await session.commit()

        async with session_factory() as verify_session:
            remaining_prefs = (
                await verify_session.execute(select(UserPreference))
            ).scalars().all()
            remaining_journeys = (
                await verify_session.execute(select(Journey))
            ).scalars().all()
            remaining_stops = (
                await verify_session.execute(select(JourneyStop))
            ).scalars().all()
            assert remaining_prefs == []
            assert remaining_journeys == []
            assert remaining_stops == []
    finally:
        await engine.dispose()

