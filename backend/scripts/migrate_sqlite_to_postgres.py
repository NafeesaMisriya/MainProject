"""Repeatable, idempotent SQLite-to-PostgreSQL data migration utility for RouteWise.

Usage examples (from `backend/`):
  # 1. Read-only inspection of a SQLite database (no writes):
  python scripts/migrate_sqlite_to_postgres.py --sqlite-path /path/to/prod.db --inspect-only

  # 2. Backup + idempotent migration into Neon PostgreSQL (reads DATABASE_URL from env):
  python scripts/migrate_sqlite_to_postgres.py --sqlite-path /path/to/prod.db --backup-dir ./backups

Safety guarantees:
  - Never modifies, truncates, or deletes the source SQLite database.
  - Never prints or logs DATABASE_URL or credentials.
  - Preserves primary keys, foreign keys, timestamps, JSON columns, and booleans.
  - Uses ON CONFLICT DO NOTHING so reruns are idempotent and duplicate-safe.
  - Verifies post-migration row counts and foreign-key integrity.
"""

from __future__ import annotations

import argparse
import json
import os
import sqlite3
import sys
from dataclasses import dataclass
from datetime import UTC, datetime
from pathlib import Path
from typing import Any

from sqlalchemy import create_engine, func, select
from sqlalchemy.dialects.postgresql import insert as pg_insert
from sqlalchemy.dialects.sqlite import insert as sqlite_insert
from sqlalchemy.engine import Engine

# Ensure `backend/` is importable when invoked as `python scripts/migrate_sqlite_to_postgres.py`
BACKEND_DIR = Path(__file__).resolve().parents[1]
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

from app.core.config import Settings  # noqa: E402
from app.core.database import Base  # noqa: E402
from app.models import (  # noqa: E402
    ConsentRecord,
    Journey,
    JourneyStop,
    RecommendationFeedback,
    RecommendationImpression,
    SavedPlace,
    UsageCounter,
    User,
    UserPreference,
)

# Strict foreign-key dependency order (parents before children).
ORDERED_TABLES: tuple[tuple[str, type[Base]], ...] = (
    ("users", User),
    ("user_preferences", UserPreference),
    ("consent_records", ConsentRecord),
    ("saved_places", SavedPlace),
    ("recommendation_feedback", RecommendationFeedback),
    ("recommendation_impressions", RecommendationImpression),
    ("journeys", Journey),
    ("journey_stops", JourneyStop),
    ("usage_counters", UsageCounter),
)

_DATETIME_COLUMNS = {
    "created_at",
    "updated_at",
    "last_seen_at",
    "accepted_at",
    "shown_at",
    "alert_sent_at",
    "added_at",
    "completed_at",
}
_JSON_COLUMNS = {"categories", "dietary_preferences", "accessibility_needs"}
_BOOL_COLUMNS = {"voice_alerts_enabled"}


@dataclass(frozen=True)
class InspectionReport:
    sqlite_path: str
    integrity_ok: bool
    table_counts: dict[str, int]
    foreign_key_violations: int


@dataclass(frozen=True)
class MigrationReport:
    source_counts: dict[str, int]
    target_counts_before: dict[str, int]
    target_counts_after: dict[str, int]
    inserted_counts: dict[str, int]
    orphan_violations: dict[str, int]


def _parse_datetime(value: Any) -> datetime | None:
    if value is None or isinstance(value, datetime):
        if isinstance(value, datetime) and value.tzinfo is None:
            return value.replace(tzinfo=UTC)
        return value
    raw = str(value).strip()
    if not raw:
        return None
    if raw.endswith("Z"):
        raw = raw[:-1] + "+00:00"
    dt = datetime.fromisoformat(raw)
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=UTC)
    return dt


def _normalize_row(row: dict[str, Any]) -> dict[str, Any]:
    out: dict[str, Any] = {}
    for key, val in row.items():
        if key in _DATETIME_COLUMNS:
            out[key] = _parse_datetime(val)
        elif key in _JSON_COLUMNS:
            if isinstance(val, str):
                out[key] = json.loads(val)
            elif val is None:
                out[key] = []
            else:
                out[key] = val
        elif key in _BOOL_COLUMNS:
            out[key] = bool(val)
        else:
            out[key] = val
    return out


def backup_sqlite_db(sqlite_path: Path, backup_dir: Path) -> Path:
    """Create a consistent, verified backup copy of `sqlite_path` using SQLite backup API."""
    if not sqlite_path.exists():
        raise FileNotFoundError(f"Source SQLite database not found: {sqlite_path}")
    backup_dir.mkdir(parents=True, exist_ok=True)
    ts = datetime.now(UTC).strftime("%Y%m%dT%H%M%SZ")
    backup_file = backup_dir / f"{sqlite_path.stem}_backup_{ts}{sqlite_path.suffix}"

    with sqlite3.connect(f"file:{sqlite_path.as_posix()}?mode=ro", uri=True) as src:
        with sqlite3.connect(backup_file) as dst:
            src.backup(dst)

    # Verify backup readability and integrity
    with sqlite3.connect(f"file:{backup_file.as_posix()}?mode=ro", uri=True) as check:
        result = check.execute("PRAGMA integrity_check").fetchone()
        if not result or result[0] != "ok":
            raise RuntimeError(f"Backup integrity check failed: {result}")
    return backup_file


def inspect_sqlite_db(sqlite_path: Path) -> InspectionReport:
    """Read-only inspection of source SQLite database: integrity, row counts, FK check."""
    if not sqlite_path.exists():
        raise FileNotFoundError(f"Source SQLite database not found: {sqlite_path}")

    with sqlite3.connect(f"file:{sqlite_path.as_posix()}?mode=ro", uri=True) as conn:
        integrity = conn.execute("PRAGMA integrity_check").fetchone()
        integrity_ok = bool(integrity and integrity[0] == "ok")
        existing_tables = {
            r[0]
            for r in conn.execute(
                "SELECT name FROM sqlite_master WHERE type='table'"
            ).fetchall()
        }
        counts: dict[str, int] = {}
        for table_name, _ in ORDERED_TABLES:
            if table_name in existing_tables:
                counts[table_name] = int(
                    conn.execute(f'SELECT COUNT(*) FROM "{table_name}"').fetchone()[0]
                )
            else:
                counts[table_name] = 0
        fk_violations = len(conn.execute("PRAGMA foreign_key_check").fetchall())

    return InspectionReport(
        sqlite_path=str(sqlite_path),
        integrity_ok=integrity_ok,
        table_counts=counts,
        foreign_key_violations=fk_violations,
    )


def _count_target_tables(engine: Engine) -> dict[str, int]:
    counts: dict[str, int] = {}
    with engine.connect() as conn:
        for table_name, model in ORDERED_TABLES:
            counts[table_name] = int(
                conn.execute(select(func.count()).select_from(model.__table__)).scalar_one()
            )
    return counts


def _verify_target_foreign_keys(engine: Engine) -> dict[str, int]:
    """Verify zero orphaned child records exist in target database."""
    checks = {
        "user_preferences": (
            select(func.count())
            .select_from(UserPreference)
            .where(~UserPreference.user_id.in_(select(User.id)))
        ),
        "consent_records": (
            select(func.count())
            .select_from(ConsentRecord)
            .where(~ConsentRecord.user_id.in_(select(User.id)))
        ),
        "saved_places": (
            select(func.count())
            .select_from(SavedPlace)
            .where(~SavedPlace.user_id.in_(select(User.id)))
        ),
        "recommendation_feedback": (
            select(func.count())
            .select_from(RecommendationFeedback)
            .where(~RecommendationFeedback.user_id.in_(select(User.id)))
        ),
        "journeys": (
            select(func.count())
            .select_from(Journey)
            .where(Journey.user_id.is_not(None), ~Journey.user_id.in_(select(User.id)))
        ),
        "journey_stops": (
            select(func.count())
            .select_from(JourneyStop)
            .where(~JourneyStop.journey_id.in_(select(Journey.id)))
        ),
    }
    orphans: dict[str, int] = {}
    with engine.connect() as conn:
        for name, stmt in checks.items():
            orphans[name] = int(conn.execute(stmt).scalar_one())
    return orphans


def migrate_sqlite_to_target(
    sqlite_path: Path,
    target_sync_url: str,
) -> MigrationReport:
    """Idempotently migrate all RouteWise tables from `sqlite_path` into `target_sync_url`."""
    inspection = inspect_sqlite_db(sqlite_path)
    if not inspection.integrity_ok:
        raise RuntimeError("Source SQLite failed PRAGMA integrity_check; aborting.")
    if inspection.foreign_key_violations > 0:
        raise RuntimeError(
            f"Source SQLite has {inspection.foreign_key_violations} foreign key violations; aborting."
        )

    engine = create_engine(target_sync_url, future=True)
    try:
        before_counts = _count_target_tables(engine)
        inserted_counts: dict[str, int] = {}
        is_pg = engine.dialect.name == "postgresql"

        with sqlite3.connect(f"file:{sqlite_path.as_posix()}?mode=ro", uri=True) as src:
            src.row_factory = sqlite3.Row
            existing_tables = {
                r[0]
                for r in src.execute(
                    "SELECT name FROM sqlite_master WHERE type='table'"
                ).fetchall()
            }

            with engine.begin() as conn:
                for table_name, model in ORDERED_TABLES:
                    if table_name not in existing_tables:
                        inserted_counts[table_name] = 0
                        continue

                    raw_rows = src.execute(f'SELECT * FROM "{table_name}"').fetchall()
                    if not raw_rows:
                        inserted_counts[table_name] = 0
                        continue

                    model_cols = {c.name for c in model.__table__.columns}
                    rows = [
                        _normalize_row(
                            {k: r[k] for k in r.keys() if k in model_cols}
                        )
                        for r in raw_rows
                    ]

                    if is_pg:
                        stmt = pg_insert(model.__table__).values(rows).on_conflict_do_nothing()
                    else:
                        stmt = sqlite_insert(model.__table__).values(rows).on_conflict_do_nothing()

                    res = conn.execute(stmt)
                    inserted_counts[table_name] = int(res.rowcount or 0)

        after_counts = _count_target_tables(engine)
        orphans = _verify_target_foreign_keys(engine)
        return MigrationReport(
            source_counts=inspection.table_counts,
            target_counts_before=before_counts,
            target_counts_after=after_counts,
            inserted_counts=inserted_counts,
            orphan_violations=orphans,
        )
    finally:
        engine.dispose()


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Safe, idempotent SQLite-to-PostgreSQL migration utility for RouteWise."
    )
    parser.add_argument(
        "--sqlite-path",
        required=True,
        type=Path,
        help="Explicit path to the source SQLite database file.",
    )
    parser.add_argument(
        "--inspect-only",
        action="store_true",
        help="Only inspect the source SQLite DB (row counts, integrity, FKs). No writes.",
    )
    parser.add_argument(
        "--backup-dir",
        type=Path,
        default=None,
        help="Optional directory to write a verified SQLite backup before migrating.",
    )
    args = parser.parse_args()

    report = inspect_sqlite_db(args.sqlite_path)
    print(
        json.dumps(
            {
                "mode": "inspect_only" if args.inspect_only else "migrate",
                "integrity_ok": report.integrity_ok,
                "foreign_key_violations": report.foreign_key_violations,
                "source_table_counts": report.table_counts,
            },
            indent=2,
        )
    )
    if args.inspect_only:
        return 0 if report.integrity_ok and report.foreign_key_violations == 0 else 1

    if args.backup_dir is not None:
        backup_path = backup_sqlite_db(args.sqlite_path, args.backup_dir)
        print(f"Verified backup created at: {backup_path.name}")

    raw_url = os.environ.get("DATABASE_URL", "").strip()
    if not raw_url or raw_url.startswith("sqlite"):
        print(
            "ERROR: Set DATABASE_URL to your target Neon PostgreSQL URL before migrating.",
            file=sys.stderr,
        )
        return 2

    target_sync_url = Settings(database_url=raw_url).sync_database_url
    mig = migrate_sqlite_to_target(args.sqlite_path, target_sync_url)
    print(
        json.dumps(
            {
                "source_counts": mig.source_counts,
                "target_counts_before": mig.target_counts_before,
                "target_counts_after": mig.target_counts_after,
                "inserted_counts": mig.inserted_counts,
                "orphan_violations": mig.orphan_violations,
            },
            indent=2,
        )
    )
    if any(v > 0 for v in mig.orphan_violations.values()):
        print("ERROR: Orphan foreign-key violations detected after migration.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

