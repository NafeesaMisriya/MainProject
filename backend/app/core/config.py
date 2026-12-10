"""Application configuration using Pydantic Settings."""

from functools import lru_cache
from pathlib import Path

from pydantic import SecretStr, model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict

_BACKEND_DIR = Path(__file__).resolve().parents[2]
_ENV_FILE = _BACKEND_DIR / ".env"


class Settings(BaseSettings):
    """Typed environment settings with secret protection."""

    model_config = SettingsConfigDict(
        env_file=str(_ENV_FILE) if _ENV_FILE.exists() else ".env",
        env_file_encoding="utf-8",
        extra="ignore",
        case_sensitive=False,
    )

    app_name: str = "RouteWise"
    app_version: str = "0.1.0"
    app_env: str = "development"
    debug: bool = True

    database_url: str = "sqlite+aiosqlite:///./routewise.db"

    places_provider: str = "geoapify"
    routing_provider: str = "ors"
    geocoding_provider: str = "geoapify"

    geoapify_api_key: SecretStr | None = None
    ors_api_key: SecretStr | None = None
    graphhopper_api_key: SecretStr | None = None
    gemini_api_key: SecretStr | None = None
    gemini_model: str = "gemini-2.5-flash"

    enable_overpass_dev_fallback: bool = False
    enable_google_adapter: bool = False
    allow_debug_quota_override: bool = True

    geoapify_daily_limit: int = 2400
    ors_daily_limit: int = 1600
    ors_per_minute_limit: int = 30
    gemini_daily_limit: int = 400
    gemini_per_minute_limit: int = 10

    guest_daily_explore_limit: int = 60
    guest_daily_route_limit: int = 40
    guest_daily_search_limit: int = 50
    guest_daily_voice_limit: int = 80
    user_daily_explore_limit: int = 180
    user_daily_route_limit: int = 120
    user_daily_search_limit: int = 150
    user_daily_voice_limit: int = 200

    cache_ttl_seconds: int = 1800
    cache_max_entries: int = 1000
    cors_allowed_origins: str = "http://localhost,http://127.0.0.1"
    log_level: str = "INFO"

    # Phase Z8: Firebase Spark Auth (Google Sign-In only; no phone OTP) & Privacy
    firebase_project_id: str | None = None
    require_auth_for_costly_endpoints: bool = False
    privacy_policy_version: str = "2026-01"

    @property
    def is_dev(self) -> bool:
        return self.app_env.strip().lower() == "development"

    @model_validator(mode="after")
    def _enforce_postgres_in_production(self) -> "Settings":
        """Forbid silent SQLite fallback outside development (e.g. APP_ENV=production)."""
        if not self.is_dev and not self.async_database_url.startswith("postgresql+"):
            raise ValueError(
                "Production (APP_ENV=production) requires a PostgreSQL DATABASE_URL; "
                "SQLite fallback is not permitted."
            )
        return self

    @property
    def overpass_allowed(self) -> bool:
        """Overpass is strictly a dev-only fallback and forbidden outside development."""
        return self.is_dev and self.enable_overpass_dev_fallback

    @property
    def debug_quota_override_allowed(self) -> bool:
        """Developer quota override is only allowed in development with debug enabled."""
        return self.is_dev and self.debug and self.allow_debug_quota_override

    @property
    def async_database_url(self) -> str:
        """Normalize DATABASE_URL for async SQLAlchemy 2 (SQLite or Neon PostgreSQL)."""
        url = self.database_url.strip()
        if url.startswith("postgres://"):
            return "postgresql+psycopg://" + url[len("postgres://") :]
        if url.startswith("postgresql://"):
            return "postgresql+psycopg://" + url[len("postgresql://") :]
        return url

    @property
    def sync_database_url(self) -> str:
        """Normalize DATABASE_URL for synchronous Alembic migrations."""
        url = self.database_url.strip()
        if url.startswith("sqlite+aiosqlite://"):
            return url.replace("sqlite+aiosqlite://", "sqlite://", 1)
        if url.startswith("postgres://"):
            return "postgresql+psycopg://" + url[len("postgres://") :]
        if url.startswith("postgresql://"):
            return "postgresql+psycopg://" + url[len("postgresql://") :]
        if url.startswith("postgresql+asyncpg://"):
            return "postgresql+psycopg://" + url[len("postgresql+asyncpg://") :]
        return url

    @property
    def cors_origins_list(self) -> list[str]:
        return [o.strip() for o in self.cors_allowed_origins.split(",") if o.strip()]


@lru_cache(maxsize=1)
def get_settings() -> Settings:
    """Return cached application settings."""
    return Settings()

