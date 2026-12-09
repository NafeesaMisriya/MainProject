r"""Zero-secret Neon PostgreSQL inspection, initialization, and smoke-test utility (Task 10).

Reads connection strings strictly from environment variables (never prints them):
  - `NEON_DIRECT_URL` (required for `--inspect-only` and for `alembic upgrade head`)
  - `NEON_POOLED_URL` (optional for `--init-and-verify`; tests pooled app engine if set, else uses `NEON_DIRECT_URL`)

Usage (from `backend/`):
  $env:NEON_DIRECT_URL = "postgresql://..."
  $env:NEON_POOLED_URL = "postgresql://...-pooler..."
  .\.venv\Scripts\python.exe scripts\verify_neon_postgres.py --inspect-only
  .\.venv\Scripts\python.exe scripts\verify_neon_postgres.py --init-and-verify
"""

from __future__ import annotations

import argparse
import asyncio
import json
import os
import selectors
import sys
import uuid
from collections.abc import Coroutine
from pathlib import Path
from typing import Any

from alembic import command
from alembic.config import Config
from alembic.script import ScriptDirectory
from sqlalchemy import create_engine, func, inspect, select, text

BACKEND_DIR = Path(__file__).resolve().parents[1]
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

from app.core.config import Settings  # noqa: E402
from app.core.database import create_engine_and_sessionmaker  # noqa: E402
from app.models import (  # noqa: E402
    Journey,
    JourneyStop,
    SavedPlace,
    User,
    UserPreference,
)

REQUIRED_TABLES = {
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


def run_async_for_psycopg[T](coro: Coroutine[Any, Any, T]) -> T:
    """Run an async coroutine using a psycopg-compatible event loop.

    On Windows, Psycopg 3 async requires SelectorEventLoop (ProactorEventLoop is unsupported).
    On non-Windows platforms, uses the standard asyncio event loop.
    Event loops are always closed cleanly by asyncio.run().
    """
    if sys.platform == "win32":
        return asyncio.run(
            coro,
            loop_factory=lambda: asyncio.SelectorEventLoop(selectors.SelectSelector()),
        )
    return asyncio.run(coro)


def _alembic_config(sync_url: str) -> Config:
    cfg = Config(str(BACKEND_DIR / "alembic.ini"))
    cfg.set_main_option("script_location", str(BACKEND_DIR / "migrations"))
    cfg.set_main_option("sqlalchemy.url", sync_url)
    return cfg


def get_alembic_revision_info(cfg: Config) -> tuple[set[str], set[str]]:
    """Return (known_revisions, head_revisions) from the local Alembic migrations directory."""
    script_dir = ScriptDirectory.from_config(cfg)
    known = {rev.revision for rev in script_dir.walk_revisions()}
    heads = set(script_dir.get_heads())
    return known, heads


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Safe, zero-secret Neon PostgreSQL inspection, migration, and CRUD verifier."
    )
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument(
        "--inspect-only",
        action="store_true",
        help=(
            "Strictly read-only inspection using NEON_DIRECT_URL: lists existing tables, "
            "Alembic revision, and row counts without modifying the database."
        ),
    )
    mode.add_argument(
        "--init-and-verify",
        action="store_true",
        help=(
            "Inspect first (abort if unexpected tables, unexpected revisions, or non-empty "
            "application rows exist), initialize or resume at Alembic head via NEON_DIRECT_URL, "
            "verify all 9 tables, and run an ephemeral CRUD + cascade-cleanup smoke test."
        ),
    )
    return parser


def _validate_postgres_env(var_name: str, raw_value: str) -> Settings | None:
    """Validate a PostgreSQL URL from env without ever printing its value."""
    if not raw_value:
        print(
            f"ERROR: Environment variable {var_name} is not set. "
            "Provide your Neon PostgreSQL connection string in the shell environment.",
            file=sys.stderr,
        )
        return None
    if "postgres" not in raw_value.lower():
        print(
            f"ERROR: Environment variable {var_name} must be a PostgreSQL connection URL.",
            file=sys.stderr,
        )
        return None
    try:
        return Settings(app_env="production", database_url=raw_value)
    except Exception:
        print(
            f"ERROR: Environment variable {var_name} is not a valid PostgreSQL connection URL.",
            file=sys.stderr,
        )
        return None


def inspect_postgres(sync_url: str) -> dict[str, object]:
    """Strictly read-only inspection of tables, row counts, and Alembic revisions."""
    engine = create_engine(sync_url, future=True)
    try:
        with engine.connect() as conn:
            ok = conn.execute(text("SELECT 1")).scalar_one() == 1
            insp = inspect(conn)
            schema = "public" if engine.dialect.name == "postgresql" else None
            tables = sorted(insp.get_table_names(schema=schema))
            counts: dict[str, int] = {}
            for tbl in tables:
                counts[tbl] = int(
                    conn.execute(text(f'SELECT COUNT(*) FROM "{tbl}"')).scalar_one()
                )
            alembic_revs: list[str] = []
            if "alembic_version" in tables:
                alembic_revs = list(
                    conn.execute(text("SELECT version_num FROM alembic_version"))
                    .scalars()
                    .all()
                )
            return {
                "select_1_ok": ok,
                "dialect": engine.dialect.name,
                "tables": tables,
                "counts": counts,
                "alembic_revisions": alembic_revs,
            }
    finally:
        engine.dispose()


async def _cleanup_smoke_user(session_factory: Any, smoke_uid: str) -> None:
    """Best-effort cleanup of the temporary smoke-test user and cascaded children."""
    async with session_factory() as session:
        existing = (
            await session.execute(select(User).where(User.firebase_uid == smoke_uid))
        ).scalar_one_or_none()
        if existing is not None:
            await session.delete(existing)
            await session.commit()


async def run_ephemeral_crud_smoke_test(
    async_url: str,
    *,
    _after_insert_hook: Any = None,
) -> dict[str, object]:
    """Create, read-back, verify cascade delete, and guarantee cleanup on failure."""
    engine, session_factory = create_engine_and_sessionmaker(async_url)
    smoke_uid = f"smoke-test-{uuid.uuid4()}"
    created_user_id: str | None = None
    try:
        try:
            async with session_factory() as session:
                select_1_ok = (await session.execute(text("SELECT 1"))).scalar_one() == 1
                assert select_1_ok

                user = User(firebase_uid=smoke_uid, display_name="Smoke Test", tier="user")
                session.add(user)
                await session.flush()
                created_user_id = user.id

                session.add(
                    UserPreference(
                        user_id=user.id,
                        categories=["cafe"],
                        preferred_radius_meters=3000,
                        voice_alerts_enabled=True,
                        alert_frequency="normal",
                    )
                )
                session.add(
                    SavedPlace(
                        user_id=user.id,
                        place_id="smoke:place:1",
                        provider="geoapify",
                        collection="saved",
                    )
                )
                session.add(
                    Journey(
                        user_id=user.id,
                        mode="destination",
                        original_destination_place_id="smoke:dest:1",
                        original_destination_name="Smoke Dest",
                        original_destination_lat=10.0,
                        original_destination_lng=76.0,
                        stops=[
                            JourneyStop(
                                place_id="smoke:stop:1",
                                name="Smoke Stop",
                                latitude=10.01,
                                longitude=76.01,
                                sequence=1,
                                status="pending",
                            )
                        ],
                    )
                )
                await session.commit()

            if _after_insert_hook is not None:
                _after_insert_hook()

            # Read-back verification across all created tables
            async with session_factory() as session:
                fetched_user = (
                    await session.execute(select(User).where(User.firebase_uid == smoke_uid))
                ).scalar_one()
                fetched_pref = (
                    await session.execute(
                        select(UserPreference).where(UserPreference.user_id == fetched_user.id)
                    )
                ).scalar_one()
                fetched_place = (
                    await session.execute(
                        select(SavedPlace).where(SavedPlace.user_id == fetched_user.id)
                    )
                ).scalar_one()
                fetched_journey = (
                    await session.execute(
                        select(Journey).where(Journey.user_id == fetched_user.id)
                    )
                ).scalar_one()
                fetched_stop = (
                    await session.execute(
                        select(JourneyStop).where(JourneyStop.journey_id == fetched_journey.id)
                    )
                ).scalar_one()

                read_back_ok = (
                    fetched_user.display_name == "Smoke Test"
                    and fetched_pref.categories == ["cafe"]
                    and fetched_place.place_id == "smoke:place:1"
                    and fetched_journey.original_destination_place_id == "smoke:dest:1"
                    and fetched_stop.place_id == "smoke:stop:1"
                )
                assert read_back_ok

                await session.delete(fetched_user)
                await session.commit()

            # Cascade-delete verification
            async with session_factory() as session:
                remaining_user = (
                    await session.execute(select(User).where(User.firebase_uid == smoke_uid))
                ).scalar_one_or_none()
                remaining_prefs = int(
                    (
                        await session.execute(
                            select(func.count())
                            .select_from(UserPreference)
                            .where(UserPreference.user_id == created_user_id)
                        )
                    ).scalar_one()
                )
                remaining_places = int(
                    (
                        await session.execute(
                            select(func.count())
                            .select_from(SavedPlace)
                            .where(SavedPlace.user_id == created_user_id)
                        )
                    ).scalar_one()
                )
                remaining_journeys = int(
                    (
                        await session.execute(
                            select(func.count())
                            .select_from(Journey)
                            .where(Journey.user_id == created_user_id)
                        )
                    ).scalar_one()
                )
                remaining_stops = int(
                    (
                        await session.execute(
                            select(func.count())
                            .select_from(JourneyStop)
                            .where(JourneyStop.place_id == "smoke:stop:1")
                        )
                    ).scalar_one()
                )
                cascade_ok = (
                    remaining_user is None
                    and remaining_prefs == 0
                    and remaining_places == 0
                    and remaining_journeys == 0
                    and remaining_stops == 0
                )
                return {
                    "dialect": engine.dialect.name,
                    "select_1_ok": select_1_ok,
                    "read_back_ok": read_back_ok,
                    "cascade_cleanup_ok": cascade_ok,
                    "crud_and_cascade_cleanup_ok": cascade_ok,
                }
        finally:
            if created_user_id is not None:
                try:
                    await _cleanup_smoke_user(session_factory, smoke_uid)
                except Exception:
                    pass
    finally:
        await engine.dispose()


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)

    direct_raw = os.environ.get("NEON_DIRECT_URL", "").strip()
    direct_settings = _validate_postgres_env("NEON_DIRECT_URL", direct_raw)
    if direct_settings is None:
        return 2

    pooled_settings = direct_settings
    if args.init_and_verify:
        pooled_raw = os.environ.get("NEON_POOLED_URL", "").strip()
        if pooled_raw:
            validated_pooled = _validate_postgres_env("NEON_POOLED_URL", pooled_raw)
            if validated_pooled is None:
                return 2
            pooled_settings = validated_pooled

    cfg = _alembic_config(direct_settings.sync_database_url)
    known_revisions, head_revisions = get_alembic_revision_info(cfg)

    before = inspect_postgres(direct_settings.sync_database_url)
    print("INSPECTION:", json.dumps(before, indent=2))

    existing_tables = set(before["tables"])  # type: ignore[arg-type]
    unexpected = existing_tables - REQUIRED_TABLES - {"alembic_version"}
    if unexpected:
        print(
            f"STOP: Unexpected tables found in Neon: {sorted(unexpected)}",
            file=sys.stderr,
        )
        return 1

    existing_revs = set(before["alembic_revisions"])  # type: ignore[arg-type]
    unknown_revs = existing_revs - known_revisions
    if unknown_revs:
        print(
            f"STOP: Unexpected Alembic revision(s) found in Neon: {sorted(unknown_revs)}",
            file=sys.stderr,
        )
        return 1

    if existing_tables and "alembic_version" not in existing_tables:
        print(
            "STOP: Existing tables found without alembic_version tracking table. "
            "Aborting without modifying.",
            file=sys.stderr,
        )
        return 1

    non_empty = {
        k: v
        for k, v in (before["counts"]).items()  # type: ignore[union-attr]
        if k != "alembic_version" and v > 0
    }
    if non_empty:
        print(
            f"STOP: Existing application records found in Neon: {non_empty}. "
            "Aborting without modifying.",
            file=sys.stderr,
        )
        return 1

    if args.inspect_only:
        return 0

    already_at_head = (
        existing_revs == head_revisions and REQUIRED_TABLES.issubset(existing_tables)
    )
    if already_at_head:
        print(
            f"SCHEMA_STATUS: Expected schema already initialized at Alembic head "
            f"{sorted(head_revisions)} with all {len(REQUIRED_TABLES)} tables; resuming verification."
        )
    else:
        command.upgrade(cfg, "head")
        after = inspect_postgres(direct_settings.sync_database_url)
        print("AFTER_MIGRATION:", json.dumps(after, indent=2))
        missing = REQUIRED_TABLES - set(after["tables"])  # type: ignore[arg-type]
        if missing:
            print(
                f"ERROR: Missing required tables after migration: {sorted(missing)}",
                file=sys.stderr,
            )
            return 1
        after_revs = set(after["alembic_revisions"])  # type: ignore[arg-type]
        if after_revs != head_revisions:
            print(
                f"ERROR: Expected Alembic head {sorted(head_revisions)}, "
                f"found {sorted(after_revs)}.",
                file=sys.stderr,
            )
            return 1

    crud_res = run_async_for_psycopg(
        run_ephemeral_crud_smoke_test(pooled_settings.async_database_url)
    )
    print("CRUD_SMOKE_TEST:", json.dumps(crud_res, indent=2))
    return 0 if crud_res["crud_and_cascade_cleanup_ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())

