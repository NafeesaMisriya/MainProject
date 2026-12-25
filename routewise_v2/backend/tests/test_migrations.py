"""Reversible Alembic migration tests for all RouteWise v2 tables."""

from __future__ import annotations

from pathlib import Path

import sqlalchemy as sa
from alembic import command
from alembic.config import Config

_BACKEND_ROOT = Path(__file__).resolve().parents[1]

EXPECTED_TABLES = {
    "users",
    "provider_usage_ledger",
    "user_preferences",
    "user_interests",
    "user_activities",
    "saved_places",
    "recommendation_feedback",
    "place_suppressions",
    "journeys",
    "journey_stops",
}


def _alembic_config(db_url: str) -> Config:
    cfg = Config(str(_BACKEND_ROOT / "alembic.ini"))
    cfg.set_main_option("script_location", str(_BACKEND_ROOT / "migrations"))
    cfg.set_main_option("sqlalchemy.url", db_url)
    return cfg


def test_all_migrations_upgrade_downgrade_and_reapply(tmp_path: Path) -> None:
    db_path = tmp_path / "migration_test.db"
    db_url = f"sqlite:///{db_path.as_posix()}"
    cfg = _alembic_config(db_url)

    command.upgrade(cfg, "head")
    engine = sa.create_engine(db_url)
    try:
        inspector = sa.inspect(engine)
        tables = set(inspector.get_table_names())
        assert EXPECTED_TABLES.issubset(tables)
        col_names = {col["name"] for col in inspector.get_columns("users")}
        assert {"id", "firebase_uid", "guest_client_id", "display_name", "tier"}.issubset(col_names)
    finally:
        engine.dispose()

    # Reversible downgrade removes all domain tables cleanly
    command.downgrade(cfg, "base")
    engine = sa.create_engine(db_url)
    try:
        inspector = sa.inspect(engine)
        tables = set(inspector.get_table_names())
        assert tables.isdisjoint(EXPECTED_TABLES)
    finally:
        engine.dispose()

    # Re-applying upgrade head works cleanly
    command.upgrade(cfg, "head")
    engine = sa.create_engine(db_url)
    try:
        inspector = sa.inspect(engine)
        assert EXPECTED_TABLES.issubset(set(inspector.get_table_names()))
    finally:
        engine.dispose()
