# RouteWise — Requirements Compliance Audit (Phase 0)

- **Branch:** `fix/p0-stabilization` (created from `main` at `ea7584c`; uncommitted user edit in `mobile/test/features/destination_provider_test.dart` preserved)
- **Precedence Rule (`ROUTEWISE_COMPLETE.md §Contents`):** Part 1 Non-Negotiable Rules > Part Z (Zero-Cost Plan) > Volume I (MVP M2–M7) > Volume III (Appendix A1–A9) > Volume II (Production P2–P9, excluding paid Google/Cloud/Play-Store items unless explicitly approved).
- **Documentation Files Inspected (12):**
  1. `ROUTEWISE_COMPLETE.md`
  2. `docs/architecture.md`
  3. `docs/mvp-acceptance-matrix.md`
  4. `docs/demo-scripts.md`
  5. `docs/setup-zero-cost.md`
  6. `docs/privacy-policy.md`
  7. `docs/firebase-spark-setup.md`
  8. `docs/deployment-render-neon.md`
  9. `docs/deployment-oracle-neon.md`
  10. `docs/sqlite-to-neon-migration.md`
  11. `docs/multi-device-test-plan.md`
  12. `mobile/README.md`
- **Total Requirements Extracted:** 55 requirements across 10 domains.
- **Immediate Execution Scope:** Only **P0 Bug 1 (Route Navigation)** and **P0 Bug 2 (Automatic Recommendations & Voice)** are modified in Phases 1–3. All remaining requirements are audited here and deferred to Phase 4/5 after P0 verification and user approval.

---

## 1. Core Product & Proactive Discovery (Explore Mode)

| Requirement | Source file/section | Existing implementation | Status | Evidence | Action needed |
|---|---|---|---|---|---|
| **REQ-1.01** Standalone travel assistant (own map/guidance; never modify Google Maps app) | `ROUTEWISE_COMPLETE.md §Part 1, §A1` | `mobile/lib/features/map/presentation/home_map_screen.dart`, `mobile/lib/core/navigation/navigation_handoff_service.dart` | Implemented | Uses MapLibre + OpenFreeMap; optional Android intent hand-off only | None |
| **REQ-1.02** Proactive-first Explore Mode (auto-discover markers + cards once location ready) | `ROUTEWISE_COMPLETE.md §Part 1 Rule 1, §M2.4, §M4.3 AC-01/AC-24`; `docs/demo-scripts.md §Demo A` | `mobile/lib/features/explore/providers/explore_provider.dart`, `mobile/lib/features/map/presentation/home_map_screen.dart`, `backend/app/api/v1/recommendations.py` | **Broken (P0)** | Real-device testing hit `Limited mode (user_quota)` + `No places available right now (user_quota)` because mobile omits `X-RouteWise-Client-Id` (all guests share `guest:local-guest`), `budget.py` ignores `tier="user"`, corridor discovery charges 4 explore slots in prod, and `ExploreNotifier` wipes existing items on quota response | **Fix in P0 Phase 2** |
| **REQ-1.03** Sensible default preferences when none saved | `ROUTEWISE_COMPLETE.md §Part 1 Rule 1, §M2.3, §M4.3 AC-02` | `backend/app/schemas/preferences.py`, `mobile/lib/data/models/user_preferences.dart` | Implemented | Verified by `test_preferences.py` and `preferences_repository_test.dart` | None |
| **REQ-1.04** Two modes (Explore + Destination) sharing one service/ranking layer | `ROUTEWISE_COMPLETE.md §Part 1 Rule 2, §M2.1, §M3`; `docs/architecture.md §1-2` | `backend/app/services/{discovery_service,recommendation_engine,ranking_service,route_service}.py`, `mobile/lib/features/recommendations/presentation/explore_bottom_panel.dart` | Implemented | Single backend engine + shared bottom panel | Avoid duplicate Explore refresh while Destination Mode is active (**P0 Phase 2**) |
| **REQ-1.05** Explore works stationary, walking, driving, after onboarding, and after destination clear | `ROUTEWISE_COMPLETE.md §M2.4, §M4.3 AC-04/AC-13` | `mobile/lib/features/explore/providers/explore_provider.dart`, `mobile/lib/features/destination/providers/destination_provider.dart` | Partial | Works in unit/widget tests; real-device Explore was blocked by P0 `user_quota` bug | Verify after **P0 Phase 2** |
| **REQ-1.06** Movement-threshold & cooldown refresh without card flicker + manual refresh | `ROUTEWISE_COMPLETE.md §Part 1 Rule 7, §Z4, §M2.4, §M4.3 AC-05/AC-23` | `mobile/lib/features/explore/providers/explore_provider.dart`, `mobile/lib/features/map/presentation/home_map_screen.dart` | Partial | 250m + 90s gating exists, but `HomeMapScreen` triggers Explore refresh even while Destination Mode is active, and `_fetchFeed` overwrites items with `[]` on `limited_mode` | **Fix in P0 Phase 2** |
| **REQ-1.07** User-directed focused refinement (category, attribute, more, closer, why, navigate) + return to feed | `ROUTEWISE_COMPLETE.md §Part 1 Rule 3, §M2.1, §M4.3 AC-06/07/09/10` | `mobile/lib/features/explore/providers/explore_provider.dart`, `mobile/lib/features/destination/providers/destination_provider.dart`, `explore_bottom_panel.dart` | Implemented | Verified by `explore_ui_test.dart`, `voice_provider_test.dart`, `mvp_acceptance_test.dart` | Verify on device after P0 fixes |
| **REQ-1.08** Recommendation card content (name, category, distance, rating/hours honest labels, reasons, actions) | `ROUTEWISE_COMPLETE.md §Z3, §M2.4, §A2.2, §A5` | `explore_bottom_panel.dart`, `place_details_sheet.dart` | Implemented | Verified by `explore_ui_test.dart` | Add manual voice announcement on tap/action (**P0 Phase 2**) |
| **REQ-1.09** First-launch onboarding & editable Settings preferences | `ROUTEWISE_COMPLETE.md §M2.3, §M2.10, §A5, §A8 AC-21` | `onboarding_screen.dart`, `settings_screen.dart`, `preferences_provider.dart`, `backend/app/api/v1/preferences.py` | Implemented | Verified by `onboarding_and_settings_test.dart`, `test_preferences.py`, live Neon smoke test | None |
| **REQ-1.10** Feedback learning, "Why this?" breakdown, presets/trip-purpose chips, collections, budget, emergency shortcut, offline mode, debug panel | `ROUTEWISE_COMPLETE.md §M6.1-M6.6` | `feedback.py`, `recommendation_engine.py`, `explore_bottom_panel.dart`, `place_details_sheet.dart`, `debug_panel_sheet.dart` | Partial | Feedback learning, "Why" reasons, trip-purpose chips, collections (`saved`/`want_to_try`/`visited`), offline last-good feed, and debug panel exist; dedicated emergency one-tap call shortcut and smart time-context preset chips are not surfaced in UI | Audit & schedule in **Phase 4** |

---

## 2. Destination Mode & Route Navigation

| Requirement | Source file/section | Existing implementation | Status | Evidence | Action needed |
|---|---|---|---|---|---|
| **REQ-2.01** Debounced (500ms, min 3 chars) destination autocomplete search | `ROUTEWISE_COMPLETE.md §Z2, §Z4, §M2.5`; `docs/demo-scripts.md §Demo B` | `destination_search_bar.dart`, `destination_provider.dart`, `backend/app/api/v1/geocoding.py` | Implemented | Verified by `destination_provider_test.dart`, `test_route_mode.py` | Validate coordinates before routing (**P0 Phase 1**) |
| **REQ-2.02** Route geometry, polyline, ETA, distance, corridor sampling & top-K detours | `ROUTEWISE_COMPLETE.md §Z3, §M2.5, §M6.3 #15, §A2.3, §M4.3 AC-03` | `backend/app/services/route_service.py`, `ors_routing.py`, `journey_service.py`, `home_map_screen.dart`, `journey_guidance_banner.dart` | **Broken (P0)** | Real-device test showed `Route unavailable` with no polyline/distance/ETA. Selecting a destination fires duplicate uncached routing calls (`/recommendations/route` + `/journeys`), `JourneyService` ignores `TTLCache`, `JourneyGuidanceBanner` ignores `destState.routePlan` and hides error/quota reasons, camera does not fit route bounds | **Fix in P0 Phase 1** |
| **REQ-2.03** Own advisory navigation (polyline, progress, remaining distance/ETA, live speed, steps) + optional Google Maps active-leg hand-off | `ROUTEWISE_COMPLETE.md §Part 1 Rule 11, §Z3, §P4.3`; `docs/architecture.md §3` | `journey_guidance_banner.dart`, `journey_provider.dart`, `navigation_handoff_service.dart`, `MainActivity.kt` | **Broken / Partial (P0)** | Google Maps intent hand-off works, but live remaining distance, remaining duration, ETA, progress, current GPS speed, and destination-reached state are completely missing | **Fix in P0 Phase 1** |
| **REQ-2.04** Off-route detection, debounced rerouting & last-valid-route preservation | `ROUTEWISE_COMPLETE.md §Part 1 Rule 5, §M2.6, §A2.3-2.4, §M4.3 AC-15` | `journey_provider.dart`, `destination_provider.dart`, `backend/app/services/journey_service.py` | Partial | Off-route detection (120m, 30s cooldown) and last-valid-route preservation exist in unit tests, but distance-to-polyline checks vertices only (not segments), `LocationService` uses coarse 50m filter, and failed reroute reasons are not surfaced clearly | **Fix in P0 Phase 1** |
| **REQ-2.05** Foreground GPS handling, speed/accuracy capture, stale/approximate handling & recovery states | `ROUTEWISE_COMPLETE.md §Part 1 Rule 6, §M2.7, §M3.6, §M4.3 AC-14` | `location_service.dart`, `location_models.dart`, `location_provider.dart`, `location_recovery_card.dart` | Partial | Permission/recovery states work, but `UserLocation` does not capture GPS speed/speedAccuracy/heading and stream uses 50m filter | **Fix in P0 Phase 1** |
| **REQ-2.06** Speed-aware driving safety (reliable GPS speed display, short spoken replies while moving) | `ROUTEWISE_COMPLETE.md §M2.8-2.9, §M3.5, §M6.2 #12, §P4.3` | `location_models.dart`, `journey_guidance_banner.dart`, `voice_provider.dart` | **Missing (P0)** | `UserLocation` has no speed field; UI displays no speed; voice has no driving-mode brevity guard | **Fix in P0 Phases 1–2** |
| **REQ-2.07** Explicit confirmation before clearing destination | `ROUTEWISE_COMPLETE.md §Part 1 Rule 5, §M2.6, §M4.3 AC-13` | `home_map_screen.dart` (`_confirmClearDestination`), `destination_ui_test.dart` | Implemented | Confirmed dialog Cancel preserves destination, Confirm returns to Explore | None |

---

## 3. Intermediate Stops & Destination Invariant (Rule 5)

| Requirement | Source file/section | Existing implementation | Status | Evidence | Action needed |
|---|---|---|---|---|---|
| **REQ-3.01** Destination Invariant model (`original_destination`, `active_target`, `stops[]`, completed/skipped IDs) | `ROUTEWISE_COMPLETE.md §Part 1 Rule 5, §M2.6, §A3.2` | `backend/app/models/journey.py`, `journey_service.py`, `mobile/lib/data/models/journey_models.dart` | Implemented | Verified by `test_journeys.py` (58/58 backend tests) & `journey_provider_test.dart` | Phase 4 regression check |
| **REQ-3.02** Selecting recommendation during active journey adds intermediate stop by default | `ROUTEWISE_COMPLETE.md §Part 1 Rule 5, §M2.6, §M4.3 AC-11` | `place_details_sheet.dart`, `journey_provider.dart`, `backend/app/api/v1/journeys.py` | Implemented | Verified by `journey_ui_test.dart`, `test_journeys.py`, live Render smoke test | Phase 4 device verification |
| **REQ-3.03** Direct navigation from Explore mode when no destination active | `ROUTEWISE_COMPLETE.md §M2.6, §A2.2` | `journey_provider.dart` (`addIntermediateStop` when inactive) | Implemented | Starts `mode: 'direct'` journey | Phase 4 device verification |
| **REQ-3.04** Explicit confirmed destination replacement (`replace-destination`) | `ROUTEWISE_COMPLETE.md §Part 1 Rule 5, §M2.6` | `backend/app/services/journey_service.py`, `backend/tests/test_journeys.py` | Partial | Backend enforces `confirmed=True` and ownership (`400`/`404`), but mobile UI does not expose a dedicated "Replace destination" confirmation flow | Audit in **Phase 4** |
| **REQ-3.05** Stop arrival detection, complete/skip/reorder & automatic continuation to original destination | `ROUTEWISE_COMPLETE.md §M2.6, §A2.4, §M4.3 AC-12` | `journey_provider.dart`, `journey_guidance_banner.dart`, `backend/app/services/journey_service.py` | Partial | Arrival notice (80m), complete & skip buttons work in tests; stop reorder/remove UI not exposed in mobile banner | Audit in **Phase 4** |
| **REQ-3.06** Active journey persistence across app process death | `ROUTEWISE_COMPLETE.md §M2.6, §M3.6, §A2.1` | `journey_provider.dart`, `journey_repository.dart` | Missing | `JourneyNotifier` holds journey state only in memory; does not persist/restore active `journeyId` in `SharedPreferences` on relaunch | Audit & implement in **Phase 4** |

---

## 4. Two-Way Voice, Automatic Announcements & Manual Commands (Rule 4)

| Requirement | Source file/section | Existing implementation | Status | Evidence | Action needed |
|---|---|---|---|---|---|
| **REQ-4.01** Push-to-talk native Android STT + TTS, transcript, stop-speaking, background cleanup | `ROUTEWISE_COMPLETE.md §Part 1 Rule 4, §Z2, §M2.8, §M4.3 AC-19` | `voice_services.dart`, `MainActivity.kt`, `voice_provider.dart`, `voice_assistant_sheet.dart` | Implemented (Unverified on phone) | Hardened in `1ce1420` (confidence scores, `onStop()` cleanup, mic permission guard, TTS init); tested via unit/widget tests, pending real-phone verification | Verify on device in **P0 Phase 3** |
| **REQ-4.02** Voice and touch invoke the same domain services | `ROUTEWISE_COMPLETE.md §Part 1 Rule 4, §M4.3 AC-20` | `voice_provider.dart` → `exploreProvider`, `destinationProvider`, `journeyProvider` | Implemented | Verified by `mvp_acceptance_test.dart` & `voice_provider_test.dart` | None |
| **REQ-4.03** Full natural-language intent set (`show nearby places`, `find food`, `tell me more`, `navigate to this place`, `mute voice`, etc.) | `ROUTEWISE_COMPLETE.md §M2.8, §A7` | `voice_intent_parser.dart`, `voice_provider.dart` | **Partial (P0)** | Core intents exist, but `"show nearby places"`, `"tell me more"`, `"mute voice"` / `"unmute voice"` are missing or incomplete; `"next"`/`"previous"` and attribute filters (`open now`, `vegetarian`) not yet parsed | Add core missing commands in **P0 Phase 2**; full set in **Phase 4** |
| **REQ-4.04** Short-lived conversation context (120s TTL) & ordinal/deictic resolution | `ROUTEWISE_COMPLETE.md §Part 1 Rule 4, §M2.8, §M4.3 AC-08` | `voice_provider.dart`, `voice_intent_parser.dart` | Implemented | Verified by `voice_provider_test.dart` & `mvp_acceptance_test.dart` | None |
| **REQ-4.05** Ambiguity clarification, low-confidence (<0.5) guard & consequential confirmations | `ROUTEWISE_COMPLETE.md §Part 1 Rule 4, §M2.8, §M4.3 AC-17/18` | `voice_provider.dart`, `MainActivity.kt` | Implemented | Verified by `voice_provider_test.dart` (native `CONFIDENCE_SCORES` forwarded) | Verify on device |
| **REQ-4.06** Automatic proactive voice announcements (deduplicated, cooldown, mute/settings-aware, no STT/nav interference) | `ROUTEWISE_COMPLETE.md §M2.9, §M4.3 AC-16, §A2.5` | **Missing in `voice_provider.dart` & `home_map_screen.dart`** | **Broken / Missing (P0)** | Zero automatic announcement trigger exists when new eligible recommendations arrive; manual card tap does not announce; users reported no automatic voice recommendations | **Fix in P0 Phase 2** |
| **REQ-4.07** Multilingual voice (English + Hindi) | `ROUTEWISE_COMPLETE.md §M2.10, §M6.2 #10` | `voice_intent_parser.dart` | Missing | English only currently | Defer to **Phase 4** |

---

## 5. Ranking, Filtering, No-Fabrication & Honesty (Rule 6)

| Requirement | Source file/section | Existing implementation | Status | Evidence | Action needed |
|---|---|---|---|---|---|
| **REQ-5.01** Deterministic, configurable ExploreScore & RouteScore formulas | `ROUTEWISE_COMPLETE.md §Z3, §M3.1, §A3.1` | `backend/app/services/recommendation_engine.py`, `ranking_service.py` | Implemented | Verified by `test_recommendation_engine.py` | None |
| **REQ-5.02** Bayesian rating adjustment + neutral scoring (`0.5`) when rating/hours missing | `ROUTEWISE_COMPLETE.md §Part 1 Rule 6, §Z3, §Z8 AC-Z2` | `backend/app/services/recommendation_engine.py`, `geoapify_places.py` | Implemented | Verified by `test_recommendation_engine.py` & `test_providers.py` | None |
| **REQ-5.03** Deduplication, category diversity, dismissed suppression & repetition control | `ROUTEWISE_COMPLETE.md §M2.4, §M3.1, §M4.3 AC-09/22` | `discovery_service.py`, `ranking_service.py`, `feedback.py` | Implemented | Verified by `test_recommendation_engine.py` & `mvp_acceptance_test.dart` | None |
| **REQ-5.04** Grounded explainability reasons derived strictly from score inputs | `ROUTEWISE_COMPLETE.md §M3.1, §A3.5, §A7` | `recommendation_engine.py`, `place_details_sheet.dart`, `voice_provider.dart` | Implemented | Verified by `test_recommendation_engine.py` & `explore_ui_test.dart` | None |
| **REQ-5.05** Strict no-fabrication (missing data shown as `unavailable`; no fixtures in prod) | `ROUTEWISE_COMPLETE.md §Part 1 Rule 6, §Z3` | `geoapify_places.py`, `config.py`, `explore_bottom_panel.dart` | Implemented | Verified by `test_providers.py`, `test_config_security.py`, `explore_ui_test.dart` | None |
| **REQ-5.06** Engineering honesty & verified docs/evidence | `ROUTEWISE_COMPLETE.md §Part 1 Rules 12-13` | `docs/mvp-acceptance-matrix.md`, `docs/multi-device-test-plan.md`, `docs/requirements-compliance-audit.md` | Implemented | Ongoing discipline | Maintain in all reports |

---

## 6. Provider Abstraction, Zero-Cost Compliance, Quotas & Caching (Rules 7, 8, Part Z)

| Requirement | Source file/section | Existing implementation | Status | Evidence | Action needed |
|---|---|---|---|---|---|
| **REQ-6.01** Strict provider abstraction (`PlacesProvider`, `RoutingProvider`, `GeocodingProvider`) | `ROUTEWISE_COMPLETE.md §Part 1 Rule 8, §Z8 AC-Z6` | `backend/app/services/providers/*.py` | Implemented | Verified by `test_providers.py` | None |
| **REQ-6.02** Zero-cost compliance (Google disabled by default; Overpass dev-only) | `ROUTEWISE_COMPLETE.md §Part 1, §Z1-Z2, §Z8 AC-Z1` | `backend/app/core/config.py`, `google_stub.py`, `overpass_places.py` | Implemented | Verified by `test_config_security.py` & `test_providers.py` | None |
| **REQ-6.03** Mandatory OSM / OpenFreeMap / provider attribution | `ROUTEWISE_COMPLETE.md §Part 1 Rule 7, §Z2, §Z8 AC-Z4` | `attribution_badge.dart`, `home_map_screen.dart`, `settings_screen.dart` | Implemented | Verified by `home_map_screen_test.dart` | None |
| **REQ-6.04** Per-provider & per-user daily caps + dev-only quota override | `ROUTEWISE_COMPLETE.md §Part 1 Rule 7, §Z4, §P2.2` | `backend/app/core/budget.py`, `mobile/lib/core/network/api_client.dart`, `backend/app/services/route_service.py` | **Broken (P0)** | `budget.py:61` checks `tier == "signed_in"` instead of `"user"`; mobile `api_client.dart` never sends a unique `X-RouteWise-Client-Id` (all guests share `guest:local-guest`); `route_service.py:205` burns 4 explore quota slots per route in prod | **Fix in P0 Phase 2** |
| **REQ-6.05** Geohash TTL server cache & client last-good-feed cache | `ROUTEWISE_COMPLETE.md §Part 1 Rule 7, §Z4` | `backend/app/core/cache.py`, `discovery_service.py`, `route_service.py`, `journey_service.py`, `explore_provider.dart` | **Partial (P0)** | `DiscoveryService` and `RouteDiscoveryService` use `TTLCache`, but `JourneyService` does NOT use `TTLCache` (causes duplicate ORS calls on destination selection), and `ExploreNotifier` fails to preserve last-good items on `limited_mode` | **Fix in P0 Phases 1–2** |
| **REQ-6.06** Provider fallback, Limited Mode UI & remote kill switch | `ROUTEWISE_COMPLETE.md §Part 1 Rule 7, §Z4, §Z6 Z10, §P3.4` | `discovery_service.py`, `explore_bottom_panel.dart` | Partial | Graceful limited-mode UI exists; `/api/v1/config`, `/api/v1/usage`, and Firebase Remote Config kill switch not yet implemented | Audit in **Phase 4** |

---

## 7. Auth, Guest Mode, Sync, Consent, Export & Deletion (Rule 9)

| Requirement | Source file/section | Existing implementation | Status | Evidence | Action needed |
|---|---|---|---|---|---|
| **REQ-7.01** Firebase Spark Google Sign-In + Guest Mode + RS256 backend verification | `ROUTEWISE_COMPLETE.md §Part 1 Rule 9, §Z6 Z8`; `docs/firebase-spark-setup.md` | `backend/app/core/auth.py`, `mobile/lib/core/auth/auth_service.dart`, `FirebaseAuthHelper.kt` | Implemented (Release SHA-1 Unverified) | RS256 verified by `test_account_auth.py` and live Render `401` probe; release APK Google Sign-In requires release SHA-1 in Firebase Console | Verify on physical phone in **Phase 4** |
| **REQ-7.02** Idempotent guest-to-account migration & clean sign-out isolation | `ROUTEWISE_COMPLETE.md §Z6 Z8, §P3.2` | `backend/app/api/v1/account.py`, `account_provider.dart` | Implemented | Verified by `test_cross_device_sync.py` | Verify on 2 phones in **Phase 4** |
| **REQ-7.03** Cross-device preference & saved-place sync | `ROUTEWISE_COMPLETE.md §Part 1 Rule 9, §Z6 Z8` | `preferences.py`, `feedback.py`, `preferences_repository.dart` | Implemented | Verified by `test_cross_device_sync.py` & live Neon smoke test | Verify on 2 phones in **Phase 4** |
| **REQ-7.04** Versioned in-app consent & privacy policy (`2026-01`) | `ROUTEWISE_COMPLETE.md §Part 1 Rule 9, §Z6 Z13`; `docs/privacy-policy.md` | `account.py`, `privacy_policy_screen.dart`, `docs/privacy-policy.md` | Implemented | Verified by `account_privacy_test.dart` | None |
| **REQ-7.05** In-app JSON data export (`location_history_stored=false`) | `ROUTEWISE_COMPLETE.md §Part 1 Rule 9, §P3.4` | `account.py` (`GET /api/v1/account/export`), `settings_screen.dart` | Implemented | Verified by `test_cross_device_sync.py` & live Neon smoke test | None |
| **REQ-7.06** In-app account & data deletion with full DB cascade | `ROUTEWISE_COMPLETE.md §Part 1 Rule 9, §P3.2` | `account.py` (`DELETE /api/v1/account/me`), `journeys.py` (`692e9e2`) | Implemented | Verified by `test_journeys.py`, `test_cross_device_sync.py`, & live Neon journey/account smoke tests | None |

---

## 8. Security, Secrets, Permissions & Release Readiness (Rule 10)

| Requirement | Source file/section | Existing implementation | Status | Evidence | Action needed |
|---|---|---|---|---|---|
| **REQ-8.01** Secrets hygiene, `.env.example`, `.gitignore`, CI secrets scan | `ROUTEWISE_COMPLETE.md §Part 1 Rule 10, §Z6 Z11` | `.gitignore`, `backend/.env.example`, `mobile/android/key.properties.example`, `test_config_security.py` | Partial | Zero secrets tracked in Git; `.github/workflows/` CI secrets/dependency scan not yet added | Audit in **Phase 4** |
| **REQ-8.02** Redacted structured logging (no tokens or precise coords) | `ROUTEWISE_COMPLETE.md §Part 1 Rule 10, §M3.5` | `backend/app/core/logging.py`, `mobile/lib/core/logging/app_logger.dart` | Implemented | Verified by `test_error_handling.py`, `test_config_security.py`, `app_config_and_logger_test.dart` | None |
| **REQ-8.03** Input validation, parameterised SQL, rate limits & CORS | `ROUTEWISE_COMPLETE.md §Part 1 Rule 10, §Z6 Z11` | `backend/app/schemas/*.py`, `main.py`, `budget.py` | Partial | Pydantic + SQLAlchemy parameterised queries + CORS + user/provider quotas exist; per-IP rate-limit & max-body-size middleware not explicitly added | Audit in **Phase 4** |
| **REQ-8.04** Mobile production HTTPS enforcement (reject localhost/10.0.2.2/http) | `docs/deployment-render-neon.md §6` | `mobile/lib/core/config/app_config.dart` | Implemented | Verified by `app_config_and_logger_test.dart` | None |
| **REQ-8.05** Least-privilege Android permissions (foreground location + on-tap mic) | `ROUTEWISE_COMPLETE.md §M2.7, §P4.2` | `mobile/android/app/src/main/AndroidManifest.xml` | Implemented | Only `INTERNET`, `ACCESS_COARSE_LOCATION`, `ACCESS_FINE_LOCATION`, `RECORD_AUDIO` | None |
| **REQ-8.06** Release signing, R8/obfuscation, Crashlytics & CI/CD | `ROUTEWISE_COMPLETE.md §Z6 Z9/Z11/Z12, §P4.1` | `mobile/android/app/build.gradle.kts` (`ea7584c`) | Partial | Release signing via `key.properties` wired; Crashlytics, R8 shrink rules, and GitHub Actions CI not yet added | Audit in **Phase 4** |

---

## 9. UI/UX, Map Visibility, Navigation Hierarchy & Accessibility

| Requirement | Source file/section | Existing implementation | Status | Evidence | Action needed |
|---|---|---|---|---|---|
| **REQ-9.01** Map-centric main screen with clear route/pin/banner/attribution hierarchy | `ROUTEWISE_COMPLETE.md §A5`; `docs/architecture.md §3` | `home_map_screen.dart`, `journey_guidance_banner.dart`, `explore_bottom_panel.dart` | Partial | Map + attribution + panels exist, but active navigation lacks live ETA/remaining distance/speed/progress hierarchy and camera bounds fit | Improve navigation display in **P0 Phase 1**; full UI polish in **Phase 5** |
| **REQ-9.02** Complete screen hierarchy (Onboarding, Map, Details, Journey, Voice, Settings, Privacy, Debug) | `ROUTEWISE_COMPLETE.md §M2.10, §A5` | All 8 screen/sheet widgets in `mobile/lib/features/` | Implemented | Verified across widget tests | Polish in **Phase 5** |
| **REQ-9.03** All 14 reliability states (clear message + recovery action, no infinite loading) | `ROUTEWISE_COMPLETE.md §M3.6, §M7` | `location_recovery_card.dart`, `backend_status_banner.dart`, `explore_bottom_panel.dart`, `journey_guidance_banner.dart` | Partial | Most states handled, but `JourneyGuidanceBanner` showed opaque `Route unavailable` without reason/retry, and `ExploreBottomPanel` wiped cards on `user_quota` | **Fix in P0 Phases 1–2** |
| **REQ-9.04** Driving safety notices & `"Advisory"` guidance label | `ROUTEWISE_COMPLETE.md §Part 1 Rule 11, §M3.5, §P4.3` | `onboarding_screen.dart`, `settings_screen.dart`, `journey_guidance_banner.dart` | Implemented | Verified in UI code & tests | None |
| **REQ-9.05** Accessibility (TalkBack/contrast/text scale) & English+Hindi l10n | `ROUTEWISE_COMPLETE.md §M5 Phase 7, §P5.1` | `app_theme.dart` | Missing / Unverified | Material 3 light/dark themes exist; `flutter_localizations` `.arb` externalisation and formal TalkBack audit not done | Defer to **Phase 4–5** |

---

## 10. Deployment, Persistence & Testing

| Requirement | Source file/section | Existing implementation | Status | Evidence | Action needed |
|---|---|---|---|---|---|
| **REQ-10.01** Alembic-only schema (9 tables, SQLite dev + Neon PostgreSQL prod) | `ROUTEWISE_COMPLETE.md §M3.3, §A4`; `docs/sqlite-to-neon-migration.md` | `backend/app/core/database.py`, `backend/migrations/versions/0001_initial_schema.py` | Implemented | Verified by `test_database_migrations.py` & live Neon initialization | None |
| **REQ-10.02** One-command local backend launch (`run_local.ps1`) + zero-key mode | `ROUTEWISE_COMPLETE.md §Z8 AC-Z5`; `docs/setup-zero-cost.md` | `backend/run_local.ps1`, `local_fixture_provider.py` | Implemented | Verified by `test_health.py` & `test_providers.py` | None |
| **REQ-10.03** Render Free + Neon PostgreSQL deployment (Oracle VM alt preserved) | `docs/deployment-render-neon.md`, `docs/deployment-oracle-neon.md` | `render.yaml`, `deploy/oracle-vm/*`, `backend/scripts/verify_neon_postgres.py` | Implemented | Live Render health confirms `environment=production`, `database=ok`, `database_engine=postgresql` | None |
| **REQ-10.04** Safe SQLite-to-Neon migration & backup/restore tooling | `docs/sqlite-to-neon-migration.md` | `backend/scripts/migrate_sqlite_to_postgres.py`, `verify_neon_postgres.py` | Implemented | Verified by `test_sqlite_to_postgres_migration.py` & `test_verify_neon_postgres_cli.py` | None |
| **REQ-10.05** MVP Acceptance Suite (`AC-01..AC-24`, `AC-Z1..AC-Z6`) & multi-device physical tests | `docs/mvp-acceptance-matrix.md`, `docs/multi-device-test-plan.md` | 58 backend pytest tests + 41 Flutter tests | Partial | Automated suite passes; physical two-phone test plan pending P0 stabilization & signed APK | Re-run full suite in **P0 Phase 3**; physical tests after P0 approval |

