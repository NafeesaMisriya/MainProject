# RouteWise v1 Audit — Architecture Overview

**Task:** Phase 0 — Task 0.1 (Read-Only v1 Audit)  
**Audited Commit:** `main` @ `560413d`  
**Audit Mode:** Strictly read-only (`backend/` and `mobile/` untouched)

---

## 1. High-Level v1 Topology (`[EXISTING-V1]`)

```mermaid
flowchart TD
    subgraph Mobile["v1 Flutter Android App (mobile/lib/)"]
        Entry["main.dart -> RouteWiseApp (app.dart)\nOnboardingScreen | HomeMapScreen"]
        Providers["Riverpod StateNotifiers\nlocation | preferences | explore | destination | journey | voice | account | map"]
        Map["maplibre_gl (0.28.1) + OpenFreeMap Vector Tiles\n(AndroidView PlatformView)"]
        Dio["Dio apiDioProvider\nBearer Firebase Token + X-RouteWise-Client-Id"]
        Native["Kotlin MainActivity.kt\nroutewise/voice | routewise/auth | routewise/navigation_handoff"]
    end

    subgraph Backend["v1 FastAPI Backend (backend/app/)"]
        Main["main.py (create_app)\nCORS + Request-ID middleware + Error Handlers"]
        Routes["/api/v1/* Routers (10 modules, 30 endpoints)"]
        Core["FirebaseRs256TokenVerifier | In-Memory TTLCache | In-Memory RequestBudgetGuard"]
        Services["DiscoveryService | RouteDiscoveryService | RecommendationEngine\nRankingService | JourneyService | GeminiVoiceAgentService"]
        Reg["ProviderRegistry\nHeiGIT ORS | Geoapify (Places/Geocode/Fallback Routing) | Overpass (dev)"]
    end

    subgraph Storage["v1 Persistence"]
        Neon["Neon PostgreSQL (psycopg v3 async, PgBouncer SSL)\n9 tables (Alembic 0001_initial_schema)"]
        SQLite["Local SQLite (aiosqlite) — dev/test only"]
    end

    Entry --> Providers --> Dio --> Main --> Routes --> Services --> Reg
    Providers --> Map
    Providers --> Native
    Routes --> Core
    Services --> Neon
    Services -.-> SQLite
```

---

## 2. Backend Module Map (`backend/app/`)

| Module | File(s) | Responsibility | V2 Compatibility Assessment |
|---|---|---|---|
| **App Factory** | `main.py` | FastAPI lifespan, `create_app(settings_override)`, `X-Request-ID` middleware, CORS, exception handlers, state wiring | Clean pattern; rebuild fresh in `routewise_v2/` without v1 providers |
| **Config & DB** | `core/config.py`, `core/database.py` | `pydantic-settings`, `SecretStr`, production Postgres guard, Neon PgBouncer (`prepare_threshold=None`, `sslmode=require`), SQLite FK pragma | Neon pooling pattern reusable; v1 provider keys/limits replaced by Google Maps SKU budgets |
| **Auth** | `core/auth.py` | `FirebaseRs256TokenVerifier` (PyJWT + `cryptography` X.509 cert cache + `kid` rotation) + Guest `X-RouteWise-Client-Id` | **Strong reuse candidate** after review |
| **Cache & Budget** | `core/cache.py`, `core/budget.py` | In-memory LRU `TTLCache` (1800 s, 1000 max) and in-memory `RequestBudgetGuard` | **Inadequate for v2 Google billing:** in-memory budget resets on Render restart; v2 requires PostgreSQL-persisted SKU/element accounting |
| **Providers** | `services/providers/*` | `PlacesProvider`, `RoutingProvider`, `GeocodingProvider` ABCs + Geoapify, HeiGIT ORS, dev Overpass, `google_stub.py`, `local_fixture_provider.py` | **Incompatible with v2:** v2 uses Google Maps Platform (`Places API New`, `Routes API`) with explicit field masks & ToS compliance |
| **Discovery & Routing** | `services/discovery_service.py`, `services/route_service.py` | Precision-6 geohash Explore cache, multi-point corridor circle sampling, tangent-plane polyline projection, top-3 single-route detours | Pure polyline projection math reusable; discovery/detour rebuilt around Google Places Search Along Route + Routes Matrix |
| **Recommendation & Ranking** | `services/recommendation_engine.py`, `services/ranking_service.py` | Monolithic 7-factor `ExploreWeights` + additive `diet_bonus`, dismissal drop, category diversity band | **Incompatible with v2:** lacks 6-factor travel-only `B`, category strategies, cosine similarity `I`, `α` blending, confidence/margin gate |
| **Journey** | `services/journey_service.py` | Immutable `original_destination`, ordered `JourneyStop` (`MAX_PENDING_STOPS = 5`), last-valid route preservation | Pattern sound, but DB stop mutation is non-transactional on reroute failure |
| **Voice** | `services/voice_agent_service.py` | `GeminiVoiceAgentService` (`gemini-2.5-flash`, `thinkingBudget: 0`) returning action or free-text `reply_only` | **Incompatible with v2 Rule R13:** v2 uses rules-first typed intents, optional LLM disabled by default and never generating free-text factual replies |

---

## 3. Flutter Mobile Module Map (`mobile/lib/`)

| Layer | Key Files | Responsibility | V2 Compatibility Assessment |
|---|---|---|---|
| **Entry & Config** | `main.dart`, `app/app.dart`, `core/config/app_config.dart` | Riverpod root, onboarding gate, `--dart-define=API_BASE_URL` HTTPS production guard | `AppConfig` production HTTPS guard is clean and reusable |
| **Networking** | `core/network/api_client.dart`, `data/repositories/*` | `Dio` client injecting Firebase Bearer token + persisted `X-RouteWise-Client-Id` | Clean pattern; adapt to v2 `/v1/*` contracts |
| **Location** | `core/location/location_service.dart`, `features/location/*` | Foreground-only `geolocator` (`distanceFilter: 50 m`), accuracy/permission/service recovery UI | Good foundation; v2 adds speed smoothing, jump rejection, and `accuracy <= 50 m / age <= 10 s` announcement gate |
| **Map & UI** | `features/map/*`, `features/explore/*`, `features/destination/*` | `maplibre_gl` PlatformView, OpenFreeMap styles, route preview, Driving Mode strip | **Replaced in v2** by `google_maps_flutter` (Maps SDK for Android) |
| **Journey UI** | `features/journey/*`, `core/navigation/navigation_handoff_service.dart` | Active navigation state, polyline projection, stop management, optional external Google Maps intent | Rebuilt cleanly with Google Maps + transactional stop confirmation |
| **Voice & Android** | `core/voice/voice_services.dart`, `features/voice/*`, `MainActivity.kt`, `FirebaseAuthHelper.kt` | 1,751-line `VoiceNotifier`, `VoiceIntentParser`, native Kotlin `SpeechRecognizer` + `TextToSpeech` + Firebase Google Sign-In | **Decompose in v2:** remove default continuous hands-free loop; add mandatory confirmation before journey mutations |

---

## 4. Deployment & Environment Configuration (`render.yaml`)

- Hosted on **Render Free Web Service** (`rootDir: backend`, Python `3.13.2`, `uvicorn app.main:app --host 0.0.0.0 --port $PORT --proxy-headers --forwarded-allow-ips=*`, health check `/api/v1/health`).
- Connected to external **Neon Free PostgreSQL** via `DATABASE_URL` (pooled `-pooler` SSL URL; local Alembic migrations use `NEON_DIRECT_URL`).
- Production validator in `config.py` forbids SQLite fallback when `APP_ENV != development`.
- **Gap for v2:** `render.yaml` declares Geoapify/ORS/Gemini env vars and has no Google Maps Platform server-key or persistent SKU budget env vars.

