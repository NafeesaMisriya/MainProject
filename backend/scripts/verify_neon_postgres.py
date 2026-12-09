"""Zero-secret Neon PostgreSQL initialization and smoke-test utility (Task 10).

Reads connection strings strictly from environment variables (never prints them):
  - `NEON_DIRECT_URL` (preferred for inspection + `alembic upgrade head`)
  - `NEON_POOLED_URL` (optional; tests pooled app engine if provided, else uses `NEON_DIRECT_URL`)

Usage (from `backend/`):
  $env:NEON_DIRECT_URL = "postgresql://..."
  $env:NEON_POOLED_URL = "postgresql://...-pooler..."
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


def inspect_postgres(sync_url: str) -> dict[str, object]:
    engine = create_engine(sync_url, future=True)
    try:
        with engine.connect() as conn:
            ok = conn.execute(text("SELECT 1")).scalar_one() == 1
            insp = inspect(conn)
            tables = sorted(insp.get_table_names(schema="public"))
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


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Safe, zero-secret Neon PostgreSQL inspection, migration, and CRUD verifier."
    )
    parser.add_argument(
        "--init-and-verify",
        action="store_true",
        help="Run alembic upgrade head (only if empty or at valid RouteWise schema) and verify CRUD.",
    )
    args = parser.parse_args()

    direct_raw = (
        os.environ.get("NEON_DIRECT_URL") or os.environ.get("DATABASE_URL") or ""
    ).strip()
    pooled_raw = (os.environ.get("NEON_POOLED_URL") or direct_raw).strip()
    if not direct_raw or "postgres" not in direct_raw.lower():
        print(
            "ERROR: Set NEON_DIRECT_URL (or DATABASE_URL) to your Neon PostgreSQL URL.",
            file=sys.stderr,
        )
        return 2

    direct_settings = Settings(app_env="production", database_url=direct_raw)
    pooled_settings = Settings(app_env="production", database_url=pooled_raw)

    before = inspect_postgres(direct_settings.sync_database_url)
    print("BEFORE:", json.dumps(before, indent=2))

    existing_tables = set(before["tables"])  # type: ignore[arg-type]
    unexpected = existing_tables - REQUIRED_TABLES - {"alembic_version"}
    if unexpected:
        print(f"STOP: Unexpected tables found in Neon: {sorted(unexpected)}", file=sys.stderr)
        return 1

    non_empty = {
        k: v
        for k, v in (before["counts"]).items()  # type: ignore[union-attr]
        if k != "alembic_version" and v > 0
    }
    if non_empty:
        print(
            f"STOP: Existing application records found in Neon: {non_empty}. Aborting without modifying.",
            file=sys.stderr,
        )
        return 1

    if not args.init_and_verify:
        return 0

    cfg = Config(str(BACKEND_DIR / "alembic.ini"))
    cfg.set_main_option("script_location", str(BACKEND_DIR / "migrations"))
    cfg.set_main_option("sqlalchemy.url", direct_settings.sync_database_url)
    command.upgrade(cfg, "head")

    after = inspect_postgres(direct_settings.sync_database_url)
    print("AFTER_MIGRATION:", json.dumps(after, indent=2))
    missing = REQUIRED_TABLES - set(after["tables"])  # type: ignore[arg-type]
    if missing:
        print(f"ERROR: Missing required tables after migration: {sorted(missing)}", file=sys.stderr)
        return 1

    crud_res = asyncio.run(
        run_ephemeral_crud_smoke_test(pooled_settings.async_database_url)
    )
    print("CRUD_SMOKE_TEST:", json.dumps(crud_res, indent=2))
    return 0 if crud_res["crud_and_cascade_cleanup_ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
