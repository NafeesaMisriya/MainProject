# RouteWise Architecture (Phases 1–6 — Zero-Cost Edition)

## 1. System Overview

RouteWise is a recommendation-first travel assistant built around a **single shared domain engine** (Explore mode + Destination mode, Touch UI + Two-Way Voice) and **strict provider abstraction** so zero-cost open providers can be swapped cleanly without touching engine or UI logic.

```mermaid
flowchart TB
    subgraph CLIENT[Flutter Android App - Pending flutter doctor]
        UI[MapLibre + OpenFreeMap UI]
        VOICE[STT / Intent / TTS]
        LOCAL[Drift SQLite + SharedPreferences]
    end

    subgraph BACKEND[FastAPI Backend - Phase 1 Implemented]
        MW[Request ID + Redacted JSON Logging + Centralized Errors]
        API[/api/v1/health & future endpoints/]
        BUDGET[RequestBudgetGuard + TTLCache]
        REG[ProviderRegistry]
        PROV[PlacesProvider / RoutingProvider / GeocodingProvider]
        DB[(SQLite + Alembic Migrations)]
    end

    subgraph EXT[Zero-Cost External Providers]
        GEO[Geoapify Places & Geocoding]
        ORS[OpenRouteService Routing]
        DEV_OVP[Overpass - Dev Only]
        FIX[LocalFixture - Tests/Demo]
        GOOG[Google Stubs - Disabled]
    end

    CLIENT <-->|HTTPS/HTTP JSON| MW --> API
    API --> BUDGET
    API --> REG --> PROV
    PROV --> GEO
    PROV --> ORS
    PROV -.dev only.-> DEV_OVP
    PROV -.tests only.-> FIX
    PROV -.disabled.-> GOOG
    API --> DB
```

## 2. Backend Module Layout (`backend/`)

- `app/main.py`: FastAPI application factory (`create_app`), CORS, `X-Request-ID` + redacted access-log middleware, and lifespan engine shutdown.
- `app/core/config.py`: Pydantic `BaseSettings` with `SecretStr` API keys and environment gates (`overpass_allowed`, `debug_quota_override_allowed`).
- `app/core/errors.py`: Centralized exception handlers converting `ProviderError` subclasses, validation errors, `SQLAlchemyError`, and unhandled exceptions into typed `ErrorResponse` payloads without leaking traces or SQL.
- `app/core/logging.py`: Single-line `JsonFormatter` + `RedactingFilter` stripping `Authorization`/`Bearer`/`apiKey` tokens and coordinates with `>2` decimal places.
- `app/core/database.py`: Async SQLAlchemy 2 engine (`aiosqlite`) enabling `PRAGMA foreign_keys=ON` on SQLite connections.
- `app/core/cache.py`: Bounded in-memory `TTLCache` with LRU-style oldest eviction and hit-rate metrics.
- `app/core/budget.py`: `RequestBudgetGuard` enforcing per-provider daily/per-minute safety caps and per-user daily caps (with a strictly dev+debug-only override helper).
- `app/models/` + `migrations/`: SQLAlchemy 2 ORM tables (`users`, `user_preferences`, `consent_records`, `saved_places`, `recommendation_feedback`, `recommendation_impressions`, `journeys`, `journey_stops`, `usage_counters`) managed exclusively via Alembic migrations.
- `app/schemas/`: Provider-agnostic Pydantic v2 contracts (`GeoPoint`, `CanonicalPlace`, `GeocodeCandidate`, `RoutePlan`, `JourneyStateSchema`, `UserPreferencesSchema`, `RecommendationFeedResponse`, `HealthResponse`, `ErrorResponse`).
- `app/services/providers/`:
  - `base.py`: Abstract `PlacesProvider`, `RoutingProvider`, `GeocodingProvider` + typed exceptions.
  - `geoapify_places.py`, `geoapify_geocoding.py`: Primary card-free Places & Geocoding adapters; leave missing ratings/hours/photos as `None` with explicit `data_availability`.
  - `ors_routing.py`: Primary card-free OpenRouteService routing adapter (`is_advisory=True`).
  - `overpass_places.py`: Strictly dev-only fallback (`ProviderDisabledError` outside `APP_ENV=development` with `ENABLE_OVERPASS_DEV_FALLBACK=true`).
  - `local_fixture_provider.py`: Synthetic fixtures for automated tests and zero-key development.
  - `google_stub.py`: Disabled-by-default Google Maps Platform stubs.
  - `registry.py`: Config-driven `ProviderRegistry`.
- `app/api/v1/health.py`: `GET /api/v1/health` reporting live DB check, non-secret provider readiness, active safety flags, cache stats, and budget snapshot.
- `app/api/v1/preferences.py`: `GET /api/v1/preferences` and `PUT /api/v1/preferences` persisting configurable user preferences in SQLite (`users` + `user_preferences`) with sensible defaults when missing.
- `app/api/v1/recommendations.py`, `geocoding.py`, `journeys.py`, `places.py`, `feedback.py`: `POST /api/v1/recommendations/explore`, `POST /api/v1/recommendations/route`, `POST /api/v1/recommendations/more`, `GET /api/v1/geocoding/search`, `/api/v1/journeys` lifecycle (`start`, `add_stop`, `complete`, `skip`, `reorder`, `reroute`, `replace-destination`, `clear`), `GET /api/v1/places/{place_id}`, `POST /api/v1/feedback/recommendations`, `GET/DELETE /api/v1/saved-places`, and `DELETE /api/v1/feedback/dismissed`.
- `app/services/discovery_service.py`, `route_service.py`, `journey_service.py`, `recommendation_engine.py`, `ranking_service.py`: Geohash (precision 6) TTL cache, route corridor sampling (capped at 4–5 samples), top-K (3) real detour computation via `RoutingProvider`, server-side Destination Invariant state machine (`JourneyService` preserving `original_destination` across intermediate stops and requiring explicit confirmation for destination replacement), per-user/per-provider budget guard, dev-only Overpass fallback, deduplication, single shared open-data-aware scoring engine for both Explore & Destination modes, and category diversity ranking.

## 3. Mobile Module Layout (`mobile/` — Phases 1–6 Implemented)

- `lib/main.dart`: `ProviderScope` root entry point.
- `lib/app/`: `RouteWiseApp` (`app.dart` routing first-launch onboarding vs map) and Material 3 light/dark themes (`theme/app_theme.dart`).
- `lib/core/config/app_config.dart`: Compile-time environment configuration via `--dart-define` (`API_BASE_URL` defaulting to `http://10.0.2.2:8000`, `MAP_STYLE_URL` defaulting to OpenFreeMap Liberty).
- `lib/core/errors/app_exception.dart`: Typed `NetworkException` and `BackendException` mapped cleanly from `DioException`.
- `lib/core/logging/app_logger.dart`: Structured logger redacting tokens/API keys and `>2`-decimal coordinates.
- `lib/core/network/api_client.dart`: Configured `Dio` provider with request/response/error logging and debug-only quota override header support.
- `lib/core/location/`: Abstract `LocationService` + foreground-only `GeolocatorLocationService` (`geolocator: 14.2.0`) and typed `UserLocation` / `LocationStatus` models (approximate & stale detection).
- `lib/data/models/` & `lib/data/repositories/`: Typed `HealthStatus` (`health_repository.dart`), `UserPreferences` (`preferences_repository.dart` backed by `shared_preferences: 2.5.6` + best-effort backend sync), `RecommendationFeed`/`CanonicalPlace` (`recommendation_repository.dart`), and `RoutePlan`/`GeocodeCandidate` (`destination_repository.dart`).
- `lib/features/onboarding/`, `lib/features/preferences/`, `lib/features/settings/`: First-launch onboarding (foreground location rationale + safety reminder + configurable category/radius/price/voice prefs), Riverpod `PreferencesNotifier`, and Settings screen (edit, reset, clear local data, permission guidance).
- `lib/features/location/`: `LocationNotifier` state machine (`checking`, `permissionDenied`, `permissionDeniedForever`, `serviceDisabled`, `unavailable`, `ready`) + `LocationRecoveryCard` with actionable recovery buttons.
- `lib/core/navigation/navigation_handoff_service.dart` + `lib/core/voice/voice_services.dart` + `MainActivity.kt` (`routewise/navigation_handoff` and `routewise/voice` `MethodChannel`s): Optional user-triggered hand-off of ONLY the active leg to Google Maps, and zero-cost native Android `SpeechRecognizer` (push-to-talk, `RECORD_AUDIO` requested only on tap) + `TextToSpeech` bridge.
- `lib/features/voice/`: Deterministic `VoiceIntentParser` (`domain/voice_intent_parser.dart`), `VoiceNotifier` (`providers/voice_provider.dart` with 120s short-lived conversation context, clarification prompts on ambiguity, Destination Invariant preservation, and shared calls to `ExploreNotifier`/`DestinationNotifier`/`JourneyNotifier`), and `VoiceAssistantSheet` (`presentation/voice_assistant_sheet.dart` with visible transcript, stop-speaking control, and typed command fallback).
- `lib/features/explore/`, `lib/features/destination/`, `lib/features/journey/`, `lib/features/recommendations/`: Unified Explore, Destination & Journey controllers (`ExploreNotifier`; `DestinationNotifier`; `JourneyNotifier` with intermediate stop lifecycle, off-route detection & last-valid-route preservation, and advisory step guidance), `DestinationSearchBar`, `JourneyGuidanceBanner`, shared `ExploreBottomPanel`, and `PlaceDetailsSheet` (`Add as stop` / `Navigate there`).
- `lib/features/map/`:
  - `providers/map_foundation_provider.dart`: Riverpod state tracking MapLibre style load and backend health check with retry.
  - `presentation/home_map_screen.dart`: Full-screen `MapLibreMap` (`maplibre_gl: 0.28.1`) rendering OpenFreeMap vector tiles, route polyline + destination pin + recommendation markers, live foreground location indicator + recenter FAB, `DestinationSearchBar`, `LocationRecoveryCard`, `BackendStatusBanner`, Settings access, and mandatory visible corner `AttributionBadge` (MapLibre, OpenFreeMap, OSM ODbL, Geoapify, OpenRouteService).


