# RouteWise MVP Acceptance Verification Matrix (`AC-01`..`AC-24`, `AC-Z1`..`AC-Z6`)

This matrix maps every non-negotiable MVP acceptance criterion from `ROUTEWISE_COMPLETE.md` to concrete automated tests in this repository.

## Core MVP Criteria (`AC-01`..`AC-24`)

| ID | Criterion | Verified By | Status |
|---|---|---|---|
| **AC-01** | Fresh launch, permission, no destination → cards + markers automatically | `mobile/test/features/explore_ui_test.dart`, `mobile/test/features/explore_provider_test.dart` | Pass |
| **AC-02** | Fresh launch, no saved preferences → sensible defaults | `mobile/test/data/preferences_repository_test.dart`, `backend/tests/test_preferences.py` | Pass |
| **AC-03** | Active destination → route-aware recommendations appear automatically | `mobile/test/features/destination_ui_test.dart`, `backend/tests/test_route_mode.py` | Pass |
| **AC-04** | Stationary, no destination → recommendations remain available | `mobile/test/features/explore_provider_test.dart` | Pass |
| **AC-05** | User moves → refresh per threshold/cooldown, no flicker | `mobile/test/features/explore_provider_test.dart` | Pass |
| **AC-06** | Category by voice → list updates | `mobile/test/features/voice_ui_test.dart`, `mobile/test/features/mvp_acceptance_test.dart` | Pass |
| **AC-07** | Category by touch/text → equivalent results | `mobile/test/features/explore_ui_test.dart`, `mobile/test/features/destination_provider_test.dart` | Pass |
| **AC-08** | "Tell me about the second one" → correct place resolved | `mobile/test/features/mvp_acceptance_test.dart`, `mobile/test/features/voice_intent_parser_test.dart` | Pass |
| **AC-09** | "Show more" → new results, repetition controlled | `mobile/test/features/mvp_acceptance_test.dart`, `backend/tests/test_explore_api.py` | Pass |
| **AC-10** | Return from focused results → general feed restored | `mobile/test/features/explore_ui_test.dart`, `mobile/test/features/destination_provider_test.dart` | Pass |
| **AC-11** | Add recommendation as stop → original destination preserved | `mobile/test/features/journey_ui_test.dart`, `mobile/test/features/journey_provider_test.dart`, `backend/tests/test_journeys.py` | Pass |
| **AC-12** | Arrive/complete stop → stop completed, route continues to destination | `mobile/test/features/journey_ui_test.dart`, `mobile/test/features/journey_provider_test.dart`, `backend/tests/test_journeys.py` | Pass |
| **AC-13** | Clear destination → returns to Explore mode | `mobile/test/features/destination_ui_test.dart`, `mobile/test/features/destination_provider_test.dart` | Pass |
| **AC-14** | Location denied → explanation + recovery path | `mobile/test/features/onboarding_and_settings_test.dart`, `mobile/test/features/location_provider_test.dart` | Pass |
| **AC-15** | API failure / offline → recoverable error, last good data kept, no crash | `mobile/test/features/explore_provider_test.dart`, `mobile/test/features/destination_provider_test.dart`, `mobile/test/features/journey_provider_test.dart`, `mobile/test/features/home_map_screen_test.dart` | Pass |
| **AC-16** | Voice alerts off → no spoken alerts | `mobile/test/features/mvp_acceptance_test.dart` | Pass |
| **AC-17** | Ambiguous voice reference → clarifying question, no action | `mobile/test/features/voice_provider_test.dart` | Pass |
| **AC-18** | Low-confidence transcript → no action executed | `mobile/test/features/mvp_acceptance_test.dart` | Pass |
| **AC-19** | "Stop speaking" → TTS stops immediately | `mobile/test/features/voice_provider_test.dart`, `mobile/test/features/voice_ui_test.dart` | Pass |
| **AC-20** | Voice vs touch → both call the same services | `mobile/test/features/voice_provider_test.dart`, `mobile/test/features/mvp_acceptance_test.dart` | Pass |
| **AC-21** | User changes preferences → ranking reflects update | `mobile/test/features/mvp_acceptance_test.dart`, `backend/tests/test_recommendation_engine.py` | Pass |
| **AC-22** | Same recommendation appears repeatedly → repetition controls reduce repeats | `mobile/test/features/mvp_acceptance_test.dart`, `backend/tests/test_recommendation_engine.py` | Pass |
| **AC-23** | Proactive feed while route or location changes → updates appropriately | `mobile/test/features/explore_provider_test.dart`, `mobile/test/features/destination_provider_test.dart` | Pass |
| **AC-24** | App never needs the user to ask first → recommending starts automatically | `mobile/test/features/explore_ui_test.dart`, `mobile/test/features/explore_provider_test.dart` | Pass |

## Zero-Cost Acceptance Additions (`AC-Z1`..`AC-Z6`)

| ID | Criterion | Verified By | Status |
|---|---|---|---|
| **AC-Z1** | No billing card or paid account anywhere in setup docs | `docs/setup-zero-cost.md`, `backend/.env.example` | Pass |
| **AC-Z2** | Place with no rating or hours → shown as "unavailable"; neutral scoring | `backend/tests/test_providers.py`, `backend/tests/test_recommendation_engine.py`, `mobile/test/features/explore_ui_test.dart` | Pass |
| **AC-Z3** | Provider daily limit reached → limited mode with cached feed, no crash | `backend/tests/test_budget_and_cache.py`, `backend/tests/test_explore_api.py`, `backend/tests/test_route_mode.py` | Pass |
| **AC-Z4** | Map screen shows required attribution | `mobile/test/features/home_map_screen_test.dart`, `mobile/lib/features/map/presentation/widgets/attribution_badge.dart` | Pass |
| **AC-Z5** | Backend runs locally with one documented command | `backend/run_local.ps1`, `docs/setup-zero-cost.md` | Pass |
| **AC-Z6** | Provider swap in config → engine and UI unchanged | `backend/tests/test_providers.py` (`test_provider_registry_swaps_by_config_only`) | Pass |

