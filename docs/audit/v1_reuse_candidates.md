# RouteWise v1 Audit — Selective Reuse Candidates vs Incompatible Components

**Task:** Phase 0 — Task 0.1 (Read-Only v1 Audit)  
**Rule R4 Reminder:** Never copy entire v1 modules wholesale into `routewise_v2/`. Each candidate below requires explicit inspection, adaptation, and human approval in the Task Report of the phase where it is proposed.

---

## 1. Small Isolated Components Worth Considering for Selective Reuse

| Component (v1 Location) | Purpose | Dependencies | V2 Compatibility & Risks |
|---|---|---|---|
| **`FirebaseRs256TokenVerifier`** (`backend/app/core/auth.py`) | Genuine RS256 Firebase ID-token verification against Google X.509 certs with `Cache-Control` and `kid` rotation | `PyJWT`, `cryptography`, `httpx` | **High compatibility.** Security-tested; adapt cleanly so guest IDs and Firebase UIDs live in separate columns rather than overloading `users.firebase_uid`. |
| **Neon Async Engine & PgBouncer Config + Windows `SelectorEventLoop` Helper** (`backend/app/core/database.py`, `backend/scripts/verify_neon_postgres.py`) | SQLAlchemy 2 async URL normalization (`postgres://` -> `postgresql+psycopg://`), `prepare_threshold=None`, `sslmode=require`, Windows Python 3.13 `psycopg` selector loop | `sqlalchemy[asyncio]`, `psycopg[binary]` | **High compatibility.** Proven on Neon Free + Render + Windows PowerShell. |
| **Pure Geometry Math (`haversine_meters`, `project_point_onto_polyline`)** (`backend/app/services/providers/base.py`, `backend/app/services/route_service.py`) | WGS84 Haversine distance and local equirectangular tangent-plane segment projection / continuous chainage | Python `math` stdlib only | **High compatibility.** Add `clip(a, 0, 1)` domain guard before `asin`, update `R_E = 6,371,008.8`, and decouple completely from v1 `RouteDiscoveryService`. |
| **Bounded `TTLCache`** (`backend/app/core/cache.py`) | 68-line LRU + monotonic TTL in-process cache | Python stdlib (`OrderedDict`, `time`) | **Conditional compatibility.** Add prefix/user invalidation for Phase 6/7/12 deletion, NEVER store OAuth tokens, and strictly enforce Google Maps ToS (never cache restricted Google content beyond permitted terms). |
| **`AppConfig` Production HTTPS Validator** (`mobile/lib/core/config/app_config.dart`) | Compile-time `--dart-define=API_BASE_URL` guard rejecting `localhost`, `10.0.2.2`, and cleartext HTTP in release builds | Flutter `foundation` only | **High compatibility.** Remove OpenFreeMap style defaults; retain HTTPS enforcement. |
| **`DeviceClientIdStore` & `apiDioProvider` Interceptor Pattern** (`mobile/lib/core/network/api_client.dart`) | Persists stable per-install Guest ID (`X-RouteWise-Client-Id`) and attaches Firebase Bearer token | `dio`, `shared_preferences` | **High compatibility.** Clean, small (~120 lines), avoids cross-device guest quota collision. |
| **Android Kotlin `TextToSpeech` `AudioAttributes` + Utterance Guard** (`mobile/android/.../MainActivity.kt` L129–L255) | Sets `USAGE_ASSISTANCE_NAVIGATION_GUIDANCE`, checks `tts.speak()` return value, handles `onError`/`onStop` idempotently | Android SDK | **Fallback candidate for Phase 9.** Prefer `flutter_tts` first if it meets audio-focus needs cleanly; fall back to this thin TTS pattern only if needed (never copy v1's continuous STT loop). |

---

## 2. v1 Components Confirmed INCOMPATIBLE With v2 (Do NOT Reuse)

| v1 Component | Reason It Must NOT Be Reused in `routewise_v2/` |
|---|---|
| `maplibre_gl` map canvas, OpenFreeMap styles & `home_map_screen.dart` map plumbing | Replaced by **`google_maps_flutter` (Google Maps SDK for Android)**; Rule R21 forbids rendering Google Maps content on non-Google maps. |
| `GeoapifyPlacesProvider`, `GeoapifyGeocodingProvider`, `GeoapifyRoutingProvider`, `OpenRouteServiceRoutingProvider`, `OverpassPlacesProvider`, `google_stub.py` | Replaced by clean **Google Places API (New)** & **Google Routes API** adapters with explicit field masks, SKU tracking, and ToS compliance. |
| `RecommendationEngine` (`ExploreWeights` + `diet_bonus`) & `RankingService` | Monolithic 7-factor formula incompatible with v2's 6-factor travel-only `B` (`ALG-1`), category strategies, cosine similarity `I`, `α`/`β_eff`, and Best-POI confidence gate. |
| In-memory `RequestBudgetGuard` (`backend/app/core/budget.py`) | Resets on Render restart and cannot track Google Maps Platform monthly per-SKU budgets or Route Matrix elements reliably; v2 requires PostgreSQL-persisted usage tracking. |
| `VoiceNotifier` (`mobile/lib/features/voice/providers/voice_provider.dart`, 1,751 lines) & `GeminiVoiceAgentService` | Monolithic god-class, default always-on hands-free loop, violates R12 (unconfirmed journey mutations), violates R13 (`reply_only` free-text Gemini responses). |
| Non-transactional `JourneyService` (`backend/app/services/journey_service.py`) | Commits stop DB mutations before rerouting succeeds and stores full route polyline JSON in DB without Google Maps ToS audit. |
| v1 Alembic `0001_initial_schema.py` & `ConsentRecord` | Missing `user_interests`, `user_activities`, `connected_accounts`, `recommendation_events`, `provider_usage_ledger`, and granular per-purpose withdrawable consent. |

