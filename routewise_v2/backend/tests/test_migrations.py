"""Reversible Alembic migration tests for RouteWise v2."""

from __future__ import annotations

from pathlib import Path

import sqlalchemy as sa
from alembic import command
from alembic.config import Config

_BACKEND_ROOT = Path(__file__).resolve().parents[1]


def _alembic_config(db_url: str) -> Config:
    cfg = Config(str(_BACKEND_ROOT / "alembic.ini"))
    cfg.set_main_option("script_location", str(_BACKEND_ROOT / "migrations"))
    cfg.set_main_option("sqlalchemy.url", db_url)
    return cfg


def test_initial_users_migration_upgrade_downgrade_and_reapply(tmp_path: Path) -> None:
    db_path = tmp_path / "migration_test.db"
    db_url = f"sqlite:///{db_path.as_posix()}"
    cfg = _alembic_config(db_url)

    command.upgrade(cfg, "head")
    engine = sa.create_engine(db_url)
    try:
        inspector = sa.inspect(engine)
        assert "users" in inspector.get_table_names()
        col_names = {col["name"] for col in inspector.get_columns("users")}
        assert {"id", "firebase_uid", "guest_client_id", "display_name", "tier"}.issubset(col_names)
        index_names = {idx["name"] for idx in inspector.get_indexes("users")}
        assert "ix_users_firebase_uid" in index_names
        assert "ix_users_guest_client_id" in index_names
    finally:
        engine.dispose()

    # Reversible downgrade removes users table cleanly
    command.downgrade(cfg, "base")
    engine = sa.create_engine(db_url)
    try:
        inspector = sa.inspect(engine)
        assert "users" not in inspector.get_table_names()
    finally:
        engine.dispose()

    # Re-applying upgrade head works cleanly
    command.upgrade(cfg, "head")
    engine = sa.create_engine(db_url)
    try:
        inspector = sa.inspect(engine)
        assert "users" in inspector.get_table_names()
    finally:
        engine.dispose()
