"""Typed environment configuration for RouteWise v2 (Google Maps Platform Edition)."""

from functools import lru_cache
from pathlib import Path

from pydantic import Field, SecretStr, model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict

_BACKEND_DIR = Path(__file__).resolve().parents[2]
_ENV_FILE = _BACKEND_DIR / ".env"


class Settings(BaseSettings):
    """Application settings with strict secret protection and production DB guard."""

    model_config = SettingsConfigDict(
        env_file=str(_ENV_FILE) if _ENV_FILE.exists() else ".env",
        env_file_encoding="utf-8",
        extra="ignore",
        case_sensitive=False,
    )

    app_name: str = "RouteWise v2"
    app_version: str = "0.1.0"
    app_env: str = "development"
    debug: bool = True
    log_level: str = "INFO"

    database_url: str = "sqlite+aiosqlite:///./routewise_v2.db"

    # Google Maps Platform (backend web-service key ONLY — never exposed to Flutter)
    google_maps_backend_api_key: SecretStr | None = None
    google_places_enabled: bool = True
    google_routes_enabled: bool = True
    google_route_matrix_enabled: bool = False
    google_navigation_sdk_enabled: bool = False

    # Google API usage guard (conservative dev defaults; human-configurable)
    google_usage_guard_enabled: bool = True
    google_places_daily_budget: int = Field(default=80, ge=0)
    google_routes_daily_budget: int = Field(default=80, ge=0)
    google_matrix_element_daily_budget: int = Field(default=200, ge=0)
    google_usage_safety_margin: float = Field(default=0.80, gt=0.0, le=1.0)

    # Authentication, CORS & token encryption
    firebase_project_id: str | None = None
    cors_allowed_origins: str = "http://localhost,http://127.0.0.1"
    token_encryption_key: SecretStr | None = None

    # Personalisation & experimental algorithm defaults (calibrated in Phase 8.9)
    personalisation_enabled_default: bool = True
    alpha_max: float = Field(default=0.25, ge=0.0, le=0.5)
    negative_interest_weight: float = Field(default=0.15, ge=0.0, le=0.5)
    recency_decay_half_life_days: float = Field(default=60.0, gt=0.0)

    # Feature flags (optional features disabled by default)
    feature_voice_llm_fallback: bool = False
    feature_hands_free_voice: bool = False
    feature_proactive_announcements: bool = True
    feature_share_content: bool = True
    feature_youtube_connector: bool = False
    feature_instagram_connector: bool = False
    feature_facebook_connector: bool = False

    # Privacy & retention (DEC-08: 0-day raw imports, 180-day derived signals)
    derived_interest_retention_days: int = Field(default=180, ge=1)
    raw_import_retention_days: int = Field(default=0, ge=0)
    privacy_policy_version: str = "2026-12"

    @property
    def is_dev(self) -> bool:
        return self.app_env.strip().lower() == "development"

    @property
    def is_test(self) -> bool:
        return self.app_env.strip().lower() == "test"

    @model_validator(mode="after")
    def _enforce_postgres_in_production(self) -> "Settings":
        """Forbid silent SQLite fallback outside development/test environments."""
        if not (self.is_dev or self.is_test) and not self.async_database_url.startswith(
            "postgresql+"
        ):
            raise ValueError(
                "Production environments require a PostgreSQL DATABASE_URL; "
                "SQLite fallback is not permitted."
            )
        return self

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

    @property
    def google_maps_configured(self) -> bool:
        if self.google_maps_backend_api_key is None:
            return False
        return bool(self.google_maps_backend_api_key.get_secret_value().strip())


@lru_cache(maxsize=1)
def get_settings() -> Settings:
    """Return cached application settings."""
    return Settings()
