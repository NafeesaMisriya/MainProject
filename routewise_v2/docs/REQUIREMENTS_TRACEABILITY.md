# RouteWise v2 — Requirements-to-Implementation Traceability Checklist

**Project:** RouteWise: A Context-Aware Travel Assistant with Adaptive Recommendations  
**Directory:** `routewise_v2/` (`feat/routewise-v2-google-maps`)  
**Source Documents Reconciled:**
1. Original product blueprint (`ROUTEWISE_COMPLETE.md` — product requirements preserved; legacy MapLibre/Geoapify/ORS stack superseded by Google Maps Platform Edition)
2. Canonical algorithm specification (`docs/architecture/ROUTEWISE_ALGORITHMS_AND_EQUATIONS.md` — `ALG-1` to `ALG-5`)
3. Product & System Architecture specs (`docs/architecture/ROUTEWISE_PRODUCT_REQUIREMENTS.md`, `ROUTEWISE_SYSTEM_ARCHITECTURE.md`)
4. Google Cloud Setup & SKU Matrix (`docs/decisions/google_cloud_setup.md`, `docs/decisions/google_maps_api_matrix.md`)

---

## Functional & Non-Functional Requirements Traceability

| ID | Requirement | Implementation Path | Automated Verification | Live Verification Status |
|---|---|---|---|---|
| **REQ-01** | Google Maps SDK for Android rendering (`google_maps_flutter`) | `mobile/lib/features/map/widgets/routewise_google_map.dart`, `mobile/android/app/build.gradle.kts`, `AndroidManifest.xml`, `GeneratedPluginRegistrant.java` (`GoogleMapsPlugin`) | 6 map unit/widget tests + Debug APK build | Pending physical Android device / Play Services emulator launch |
| **REQ-02** | Live GPS, foreground location permissions, stale/accuracy/teleport filtering | `mobile/lib/features/location/location_service.dart`, `location_provider.dart`, `location_models.dart` (`geolocator`) | `location_provider_test.dart` (GPS off, denied, teleport >55 m/s, moving/stationary) | Pending physical device GPS test |
| **REQ-03** | Google Places API (New): Nearby, Text, Search Along Route, Autocomplete, Place Details, explicit Field Masks | `backend/app/providers/google_maps/maps_places_client.py`, `field_masks.py`, `app/api/routes/places.py` | `test_google_maps_providers.py` + `test_api_end_to_end.py` | **LIVE VERIFIED (`200 OK`)** with local Demo Key on Kochi, Kerala (`searchNearby`, `autocomplete`, `searchText + searchAlongRouteParameters`, `PLACE_DETAILS_ENRICHED`) |
| **REQ-04** | Google Routes API: Compute Routes, Alternatives, Compute Route Matrix, Exact Detours | `backend/app/providers/google_maps/routes_client.py`, `polyline.py`, `app/api/routes/routes.py` | `test_google_maps_providers.py` (matrix + 403 fallback) + `test_api_end_to_end.py` | **LIVE VERIFIED (`200 OK`, 3 alternatives)** for `computeRoutes`; `computeRouteMatrix` returned `403` on Demo Key and falls back cleanly to bounded `computeRoutes` (`M <= 3`) |
| **REQ-05** | Proactive Explore Mode (no destination required) | `backend/app/services/discovery/discovery_service.py`, `mobile/lib/app/app_shell.dart` (`_MapFirstTravelTab` auto-triggers on valid GPS fix) | `test_api_end_to_end.py` (Explore mode) + `widget_test.dart` | Code & backend API verified; device GPS flow pending physical device |
| **REQ-06** | Route-Aware Destination Mode (separate GPS distance, along-route distance, exact detour distance/time) | `backend/app/services/discovery/discovery_service.py`, `mobile/lib/features/travel/widgets/recommendation_card.dart`, `travel_bottom_sheet.dart` | `test_api_end_to_end.py` (exact detour via fallback) + `test_canonical_recommendation_engine.py` | Code & mocked E2E verified; live end-to-end driving pending device test |
| **REQ-07** | Canonical Recommendation Algorithm (`ALG-1`–`ALG-5`): 6-factor `B`, `S = clip((1-α)B + αI - βπ, 0, 1)`, personalisation-off `S = B`, `Q_UNKNOWN = 0.50`, unmapped retained, mode-aware `κ`, `n=1` guard, null-safe 5-tuple sort, MMR diversity | `backend/app/services/recommendations/engine.py`, `taxonomy.py`, `personalisation.py`, `models.py` | `test_canonical_recommendation_engine.py` (all 8 strategies sum to 1.00, personalisation-off disables `α` & `βπ`, Fuel `α=0`, hard filters never overridden, single skip != dislike, sensitive-trait deny-list) | Automated unit & E2E verified |
| **REQ-08** | Map-First Google Maps-Inspired UX (full-screen map, compact search bar, 3-state collapsible bottom sheet, honest recommendation cards, light/dark themes) | `mobile/lib/app/app_shell.dart`, `destination_search_bar.dart`, `travel_bottom_sheet.dart`, `recommendation_card.dart`, `app_theme.dart` | `widget_test.dart` + `flutter analyze` (`0` issues) | Visual review on physical device pending |
| **REQ-09** | Voice-First Assistant (push-to-talk STT, navigation-attribute TTS, visible transcript, stop-speaking control, deterministic local intents, mandatory confirmation before stop mutations, text fallback) | `mobile/android/.../MainActivity.kt` (`routewise_v2/voice`), `mobile/lib/features/voice/voice_intent_parser.dart`, `voice_provider.dart`, `voice_assistant_sheet.dart` | `voice_provider_test.dart` (7 core intents, Rule R12 confirmation gate, proactive dedupe) | Automated verified; live Android mic/TTS pending physical device |
| **REQ-10** | Journey & Stopover Management with Destination Invariant (`original_destination`, `active_target`, `stops[]`, `completed_stop_ids[]`, `skipped_stop_ids[]`, atomic reroute failure recovery, owner isolation) | `backend/app/models/journey.py`, `backend/app/services/journey/journey_service.py`, `app/api/routes/journeys.py`, `mobile/lib/features/travel/travel_providers.dart` | `test_api_end_to_end.py` (add/complete stop, 403 cross-user isolation, 503 reroute rollback preserves state) | Automated E2E verified |
| **REQ-11** | Onboarding Preferences, My Interests, Saved Places, Feedback & Suppression, Privacy Deletion | `backend/app/models/preferences.py`, `app/api/routes/preferences.py`, `app/api/routes/recommendations.py`, `mobile/lib/features/interests/interests_screen.dart` | `test_api_end_to_end.py` (preferences, sensitive-trait 400 block, `not_interested` 30d suppression) | Automated E2E verified |
| **REQ-12** | Persistent API Usage Accounting, Daily Budgets, Security & No Legacy Providers | `backend/app/models/usage_ledger.py`, `usage_tracker.py`, `migrations/versions/0002_core_domain_tables.py`, `app/core/logging.py`, `app/core/auth.py` | `test_google_maps_providers.py`, `test_migrations.py`, `test_auth.py`, `test_config_and_logging.py`, `verify_all.ps1` guardrails | Verified (`0` secrets tracked, `0` legacy providers, v1 untouched) |

---

## Switching From Demo Key to Production Google Cloud Billing Keys (Zero Code Changes)

1. Create a billing-linked Google Cloud project and enable **Maps SDK for Android**, **Places API (New)**, and **Routes API** (keep Navigation SDK disabled until separately evaluated).
2. Create **two restricted keys**:
   - **Android Maps SDK Key** (restricted to package `com.routewise.routewise_v2` + SHA-1 fingerprint, API-restricted to Maps SDK for Android) -> set `GOOGLE_MAPS_ANDROID_API_KEY` in gitignored `routewise_v2/mobile/android/local.properties`.
   - **Backend Web-Service Key** (API-restricted to Places API (New) and Routes API, server IP / backend restricted) -> set `GOOGLE_MAPS_BACKEND_API_KEY` in Render / gitignored `routewise_v2/backend/.env`.
3. Configure Google Cloud Console daily quotas (remember budget alerts are NOT hard caps) alongside RouteWise's PostgreSQL `provider_usage_ledger` limits (`GOOGLE_PLACES_DAILY_BUDGET`, `GOOGLE_ROUTES_DAILY_BUDGET`, `GOOGLE_MATRIX_ELEMENT_DAILY_BUDGET`).
4. Run `alembic upgrade head` against Neon PostgreSQL (`DATABASE_URL`), then build the release APK with `--dart-define=API_BASE_URL=https://<your-backend-url>`.

