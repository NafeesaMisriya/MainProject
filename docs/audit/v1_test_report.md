# RouteWise v1 Audit — Baseline Test & Windows Environment Report

**Task:** Phase 0 — Task 0.1 & Task 0.3 (Read-Only Baseline & Environment Audit)  
**Date Executed:** 2026-12-19  
**Audited Commit:** `main` @ `560413d`  
**Zero v1 Source Files Modified:** Confirmed via `git status --short` (no failures fixed in v1 per Task 0.3 rule)

---

## 1. Windows Development Environment Audit

| Component | Verified Value / Location | Notes & Prerequisites for `routewise_v2/` |
|---|---|---|
| **OS / Shell** | Windows / PowerShell 5.1 | Use `;` instead of `&&` in PowerShell scripts; handle Windows `SelectorEventLoop` for async `psycopg` v3 scripts |
| **Git** | `git version 2.46.2.windows.1` | Repo on `main` @ `560413d` |
| **Python** | `Python 3.13.2` (`backend/.venv`) | Ready for `routewise_v2/backend/.venv` |
| **Flutter / Dart** | **Flutter `3.50.2`** (stable) / **Dart `3.14.2`** / DevTools `2.61.0` | Installed at `C:\Users\Admin\Downloads\flutter_windows_3.50.2-stable\flutter\bin` (not in default system `PATH`; prepend in PowerShell or add to User `PATH`) |
| **Java (`JAVA_HOME`)** | Eclipse Adoptium OpenJDK `17.0.13.11` | Matches Android Gradle `JavaVersion.VERSION_17` |
| **Android SDK** | `C:\Users\Admin\AppData\Local\Android\sdk` (`adb.exe` verified present) | Ready for Android builds & device installs |
| **Proxy / Loopback Gotcha** | `http_proxy` / `https_proxy` set without `NO_PROXY` | **Critical finding:** `flutter test` fails with `WebSocketException 403` on `127.0.0.1` unless `$env:NO_PROXY = "127.0.0.1,localhost"` is set in PowerShell before running Flutter tests! |

---

## 2. Live Read-Only v1 Verification Results (Executed 2026-12-19)

| Target | Exact Command | Result | Exact Observed Output |
|---|---|---|---|
| **Backend Lint** | `cd backend; .\.venv\Scripts\python.exe -m ruff check .` | **PASS (Exit 0)** | `All checks passed!` |
| **Backend Format** | `cd backend; .\.venv\Scripts\python.exe -m ruff format --check .` | **FAIL (Exit 1)** | `74 files would be reformatted, 3 files already formatted` *(pre-existing v1 gap)* |
| **Backend Tests** | `cd backend; .\.venv\Scripts\python.exe -m pytest -q` | **PASS (Exit 0)** | `84 passed, 1 warning in 9.73s` (`StarletteDeprecationWarning` on `httpx`/`TestClient`; 0 live Google calls) |
| **Flutter Format** | `cd mobile; dart format --output=none --set-exit-if-changed .` | **FAIL (Exit 1)** | `Formatted 69 files (3 changed)` — `home_map_screen.dart`, `driving_recommendation_strip.dart`, `journey_provider_test.dart` *(not edited; read-only)* |
| **Flutter Analyze** | `cd mobile; flutter analyze` | **PASS (Exit 0)** | `No issues found! (ran in 90.4s)` |
| **Flutter Tests (Default Env)** | `cd mobile; flutter test` | **ENV FAIL (Exit 1)** | `0 passed, 21 suites failed to load` — `WebSocketException 403` due to missing `NO_PROXY=127.0.0.1,localhost` |
| **Flutter Tests (With `NO_PROXY`)** | `$env:NO_PROXY = "127.0.0.1,localhost"; cd mobile; flutter test` | **FAIL (Exit 1)** | **`68 passed, 1 failed` in 31s** — pre-existing regression in `mobile/test/features/p0_navigation_and_voice_test.dart:308` (`Expected: VoiceIntentType.whyPlace`, `Actual: VoiceIntentType.askPlaceDetails`) |

---

## 3. Summary of Baseline Findings (Task 0.3 Required Categories)

### What Works in v1
- Backend FastAPI skeleton, Neon PostgreSQL async pooling, Alembic `0001_initial_schema`, RS256 Firebase token verification, guest isolation, account export/deletion cascade, and 84 mocked backend tests (`ruff check` clean).
- Flutter `flutter analyze` clean, 68/69 automated Flutter tests pass (with `NO_PROXY`), onboarding/preferences UI, MapLibre Explore/Destination views, and Kotlin native auth/TTS bridges.

### What Is Broken in v1 (Pre-Existing — Recorded, Not Fixed)
1. **Flutter regression (`p0_navigation_and_voice_test.dart:308`):** `VoiceIntentParser` now routes an earlier `whyPlace` phrase to `askPlaceDetails`, breaking 1 existing P0 test (`68/69`).
2. **Code formatting drift:** `ruff format --check` fails on `74` backend files; `dart format --set-exit-if-changed` fails on `3` mobile files.
3. **Architecture & safety defects (`D1`–`D11` in [v1_defects_and_lessons.md](file:///C:/Users/Admin/Desktop/MainPro/MainProject/docs/audit/v1_defects_and_lessons.md)):** Unconfirmed voice journey mutations (violates R12), non-transactional stop DB commits on reroute failure, synthetic `distance/11.1` duration distortion, RAM-only quota guard unsuitable for billing-linked Google Maps APIs, un-decayed feedback baked into base score, and continuous hands-free STT collisions.

### Implemented in v1 But Not Physically Verified
- Full multi-stop physical road driving (stop arrival detection -> auto-continuation to `original_destination` -> off-route reroute).
- Android process-death active-journey hydration (not implemented in v1).
- Post-`560413d` real-road OPPO A52 voice/proactive announcement latency and false-announcement rate.
- **Zero** Google Maps SDK / Google Places API (New) / Google Routes API / Navigation SDK verification (none of these exist in v1).

### Parts Not Suitable for v2 (Rebuild Fresh in `routewise_v2/`)
- `maplibre_gl` + OpenFreeMap UI; Geoapify/ORS/Overpass providers; monolithic 7-factor `RecommendationEngine` + `RankingService`; RAM-only `RequestBudgetGuard`; 1,751-line `VoiceNotifier` + `GeminiVoiceAgentService`; non-transactional `JourneyService`; v1 `0001_initial_schema.py`.

### Utilities Safe to Consider for Selective Reuse (Subject to Future Task Approval)
- `FirebaseRs256TokenVerifier`, Neon PgBouncer async config + Windows `SelectorEventLoop` helper, pure geometry helpers (`haversine_meters`, `project_point_onto_polyline` with `asin` guard), `AppConfig` HTTPS production validator, `DeviceClientIdStore` / Dio auth interceptor pattern, and (fallback only) Kotlin `TextToSpeech` `AudioAttributes` listener (full table in [v1_reuse_candidates.md](file:///C:/Users/Admin/Desktop/MainPro/MainProject/docs/audit/v1_reuse_candidates.md)).
