"""Tests for Neon PostgreSQL pooling/SSL config and idempotent SQLite-to-PostgreSQL migration utility."""

from pathlib import Path

from alembic import command
from alembic.config import Config
from app.core.database import build_engine_kwargs, create_engine_and_sessionmaker
from app.models import (
    ConsentRecord,
    Journey,
    JourneyStop,
    RecommendationFeedback,
    SavedPlace,
    UsageCounter,
    User,
    UserPreference,
)
from scripts.migrate_sqlite_to_postgres import (
    backup_sqlite_db,
    inspect_sqlite_db,
    migrate_sqlite_to_target,
)

BACKEND_DIR = Path(__file__).resolve().parents[1]


def _migrate_sqlite(db_file: Path) -> str:
    sync_url = f"sqlite:///{db_file.as_posix()}"
    cfg = Config(str(BACKEND_DIR / "alembic.ini"))
    cfg.set_main_option("script_location", str(BACKEND_DIR / "migrations"))
    cfg.set_main_option("sqlalchemy.url", sync_url)
    command.upgrade(cfg, "head")
    return sync_url


def test_neon_postgresql_engine_kwargs_enforce_bounded_pool_pgbouncer_and_ssl() -> None:
    neon_pooled = "postgresql+psycopg://u:p@ep-cool-123-pooler.us-east-2.aws.neon.tech/neondb"
    kwargs = build_engine_kwargs(neon_pooled)
    assert kwargs["pool_size"] == 3
    assert kwargs["max_overflow"] == 5
    assert kwargs["pool_pre_ping"] is True
    assert kwargs["pool_recycle"] == 300
    connect_args = kwargs["connect_args"]
    assert isinstance(connect_args, dict)
    assert connect_args["prepare_threshold"] is None
    assert connect_args["sslmode"] == "require"

    # When sslmode is already in the query string, do not duplicate it in connect_args
    neon_with_ssl = f"{neon_pooled}?sslmode=require&channel_binding=require"
    kwargs2 = build_engine_kwargs(neon_with_ssl)
    assert "sslmode" not in kwargs2["connect_args"]  # type: ignore[operator]
    assert kwargs2["connect_args"]["prepare_threshold"] is None  # type: ignore[index]

    # Local SQLite keeps lightweight defaults
    sqlite_kwargs = build_engine_kwargs("sqlite+aiosqlite:///./routewise.db")
    assert "pool_size" not in sqlite_kwargs


async def test_sqlite_backup_inspect_and_idempotent_migration_preserves_all_records(
    tmp_path: Path,
) -> None:
    src_db = tmp_path / "source.db"
    dst_db = tmp_path / "target.db"
    _migrate_sqlite(src_db)
    dst_sync_url = _migrate_sqlite(dst_db)

    # Populate source SQLite with realistic records across all relational tables
    src_engine, src_session_factory = create_engine_and_sessionmaker(
        f"sqlite+aiosqlite:///{src_db.as_posix()}"
    )
    try:
        async with src_session_factory() as session:
            user = User(firebase_uid="uid-ananya", display_name="Ananya", tier="user")
            session.add(user)
            await session.flush()

            session.add(
                UserPreference(
                    user_id=user.id,
                    categories=["cafe", "scenic"],
                    preferred_radius_meters=4500,
                    dietary_preferences=["vegetarian"],
                    accessibility_needs=[],
                    voice_alerts_enabled=False,
                    alert_frequency="low",
                )
            )
            session.add(ConsentRecord(user_id=user.id, policy_version="2026-01"))
            session.add(
                SavedPlace(
                    user_id=user.id,
                    place_id="geo:cafe:1",
                    provider="geoapify",
                    collection="want_to_try",
                    user_note="Good tea",
                )
            )
            session.add(
                RecommendationFeedback(
                    user_id=user.id,
                    place_id="geo:cafe:1",
                    category="cafe",
                    action="saved",
                )
            )
            journey = Journey(
                user_id=user.id,
                mode="destination",
                original_destination_place_id="dest:munnar",
                original_destination_name="Munnar",
                original_destination_lat=10.09,
                original_destination_lng=77.06,
                stops=[
                    JourneyStop(
                        place_id="geo:cafe:1",
                        name="Tea Stop",
                        latitude=10.07,
                        longitude=76.80,
                        sequence=1,
                        status="pending",
                    )
                ],
            )
            session.add(journey)
            session.add(
                UsageCounter(
                    user_id="firebase:uid-ananya",
                    usage_date="2026-12-09",
                    endpoint_group="explore",
                    count=3,
                )
            )
            await session.commit()
    finally:
        await src_engine.dispose()

    # 1. Verify read-only inspection
    insp = inspect_sqlite_db(src_db)
    assert insp.integrity_ok is True
    assert insp.foreign_key_violations == 0
    assert insp.table_counts["users"] == 1
    assert insp.table_counts["user_preferences"] == 1
    assert insp.table_counts["saved_places"] == 1
    assert insp.table_counts["journeys"] == 1
    assert insp.table_counts["journey_stops"] == 1

    # 2. Verify backup creation + integrity check
    backup_file = backup_sqlite_db(src_db, tmp_path / "backups")
    assert backup_file.exists()
    assert inspect_sqlite_db(backup_file).table_counts == insp.table_counts

    # 3. First migration run copies all rows with zero orphans
    mig1 = migrate_sqlite_to_target(src_db, dst_sync_url)
    assert mig1.target_counts_after == insp.table_counts
    assert all(v == 0 for v in mig1.orphan_violations.values())

    # 4. Second migration run is 100% idempotent (zero duplicates added)
    mig2 = migrate_sqlite_to_target(src_db, dst_sync_url)
    assert mig2.target_counts_after == insp.table_counts
    assert all(v == 0 for v in mig2.inserted_counts.values())

