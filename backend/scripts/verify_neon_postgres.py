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
import sys
import uuid
from pathlib import Path

from alembic import command
from alembic.config import Config
from sqlalchemy import create_engine, inspect, select, text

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
            "Inspect first (abort if unexpected tables or non-empty application rows exist), "
            "run alembic upgrade head via NEON_DIRECT_URL, verify all 9 tables, and run an "
            "ephemeral CRUD + cascade-cleanup smoke test."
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


async def run_ephemeral_crud_smoke_test(async_url: str) -> dict[str, object]:
    """Create, read, and cleanly cascade-delete a temporary smoke-test user in Neon."""
    engine, session_factory = create_engine_and_sessionmaker(async_url)
    smoke_uid = f"smoke-test-{uuid.uuid4()}"
    try:
        async with session_factory() as session:
            assert (await session.execute(text("SELECT 1"))).scalar_one() == 1
            user = User(firebase_uid=smoke_uid, display_name="Smoke Test", tier="user")
            session.add(user)
            await session.flush()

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

        async with session_factory() as session:
            fetched = (
                await session.execute(select(User).where(User.firebase_uid == smoke_uid))
            ).scalar_one()
            await session.delete(fetched)
            await session.commit()

        async with session_factory() as session:
            remaining = (
                await session.execute(select(User).where(User.firebase_uid == smoke_uid))
            ).scalar_one_or_none()
            return {
                "dialect": engine.dialect.name,
                "crud_and_cascade_cleanup_ok": remaining is None,
            }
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

    cfg = Config(str(BACKEND_DIR / "alembic.ini"))
    cfg.set_main_option("script_location", str(BACKEND_DIR / "migrations"))
    cfg.set_main_option("sqlalchemy.url", direct_settings.sync_database_url)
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

    crud_res = asyncio.run(
        run_ephemeral_crud_smoke_test(pooled_settings.async_database_url)
    )
    print("CRUD_SMOKE_TEST:", json.dumps(crud_res, indent=2))
    return 0 if crud_res["crud_and_cascade_cleanup_ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())

