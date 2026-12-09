"""Async SQLAlchemy 2 engine, session factory, and SQLite FK enforcement."""

from collections.abc import AsyncGenerator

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


def create_engine_and_sessionmaker(
    database_url: str,
) -> tuple[AsyncEngine, async_sessionmaker[AsyncSession]]:
    """Build an AsyncEngine and async_sessionmaker for SQLite or PostgreSQL."""
    is_sqlite = database_url.startswith("sqlite")
    engine_kwargs: dict[str, object] = {"echo": False, "future": True}
    if not is_sqlite:
        # Neon PostgreSQL serverless connections can drop after idle scale-to-zero.
        engine_kwargs["pool_pre_ping"] = True
        engine_kwargs["pool_recycle"] = 300
    engine = create_async_engine(database_url, **engine_kwargs)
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

