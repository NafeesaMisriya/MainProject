"""Async SQLAlchemy 2 engine, session factory, Neon PostgreSQL pooling, and SQLite FK enforcement."""

from collections.abc import AsyncGenerator
from urllib.parse import parse_qs, urlparse

from sqlalchemy import event
from sqlalchemy.ext.asyncio import (
    AsyncEngine,
    AsyncSession,
    async_sessionmaker,
    create_async_engine,
)
from sqlalchemy.orm import DeclarativeBase


class Base(DeclarativeBase):
    """Base declarative class for all ORM models."""


def _enable_sqlite_foreign_keys(engine: AsyncEngine) -> None:
    @event.listens_for(engine.sync_engine, "connect")
    def _set_sqlite_pragma(dbapi_connection, _connection_record) -> None:
        cursor = dbapi_connection.cursor()
        cursor.execute("PRAGMA foreign_keys=ON")
        cursor.close()


def build_engine_kwargs(database_url: str) -> dict[str, object]:
    """Build dialect-appropriate SQLAlchemy async engine options.

    - SQLite: lightweight local development defaults.
    - PostgreSQL (Neon + Render Free): bounded pool (max 8 conns), `pool_pre_ping`
      for serverless scale-to-zero reconnects, `prepare_threshold=None` for
      Neon PgBouncer transaction-mode pooler compatibility, and `sslmode=require`
      enforced for non-local hosts when not already specified in the URL.
    """
    is_sqlite = database_url.startswith("sqlite")
    if is_sqlite:
        return {"echo": False, "future": True}

    parsed = urlparse(database_url)
    host = (parsed.hostname or "").lower()
    query_params = parse_qs(parsed.query)

    connect_args: dict[str, object] = {}
    if database_url.startswith("postgresql+psycopg"):
        # Required for Neon PgBouncer transaction-mode pooled endpoints (`-pooler`).
        connect_args["prepare_threshold"] = None
        if "sslmode" not in query_params and host not in {"localhost", "127.0.0.1", "::1"}:
            connect_args["sslmode"] = "require"
    elif database_url.startswith("postgresql+asyncpg"):
        connect_args["statement_cache_size"] = 0
        if "ssl" not in query_params and host not in {"localhost", "127.0.0.1", "::1"}:
            connect_args["ssl"] = "require"

    return {
        "echo": False,
        "future": True,
        "pool_size": 3,
        "max_overflow": 5,
        "pool_timeout": 30,
        "pool_pre_ping": True,
        "pool_recycle": 300,
        "connect_args": connect_args,
    }


def create_engine_and_sessionmaker(
    database_url: str,
) -> tuple[AsyncEngine, async_sessionmaker[AsyncSession]]:
    """Build an AsyncEngine and async_sessionmaker for SQLite or PostgreSQL."""
    is_sqlite = database_url.startswith("sqlite")
    engine = create_async_engine(database_url, **build_engine_kwargs(database_url))
    if is_sqlite:
        _enable_sqlite_foreign_keys(engine)
    session_factory = async_sessionmaker(
        bind=engine,
        class_=AsyncSession,
        expire_on_commit=False,
        autoflush=False,
    )
    return engine, session_factory


async def get_db_session(
    session_factory: async_sessionmaker[AsyncSession],
) -> AsyncGenerator[AsyncSession]:
    """Yield an AsyncSession and ensure proper cleanup."""
    async with session_factory() as session:
        yield session
