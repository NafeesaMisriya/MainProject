# RouteWise v1 Audit — Feature Status Matrix

**Task:** Phase 0 — Task 0.1 (Read-Only v1 Audit)  
**Audited Commit:** `main` @ `560413d`

| Feature Area | v1 Implementation Status | Verified Physically on Device? | Alignment With v2 Google Maps Plan |
|---|---|---|---|
| **Google Maps SDK (`google_maps_flutter`)** | **Absent** (uses `maplibre_gl` + OpenFreeMap) | N/A | Must build fresh in v2 Phase 3 |
| **Google Places API (New) & Search Along Route** | **Absent** (`google_stub.py` only; uses Geoapify + corridor circle sampling) | N/A | Must build fresh in v2 Phase 4–5 |
| **Google Routes API & Compute Route Matrix** | **Absent** (uses HeiGIT ORS + Geoapify fallback; top-3 single-route detours) | N/A | Must build fresh in v2 Phase 4 |
| **Navigation SDK for Android** | **Absent** | N/A | Separate Phase 1.4 POC gate (`[APPROVAL REQUIRED]`) |
| **Explore Mode (No Destination)** | Implemented (GPS + flat category list + radius) | Yes (OPPO A52) | Rebuild with Google Places + 6-factor `B` + personalisation |
| **Destination Mode & Route Preview** | Implemented (preview alternatives + tap polyline + Driving Mode) | Yes (OPPO A52) | Rebuild with Google Routes + Search Along Route + exact matrix detours |
| **Pure Hard Eligibility Filters (`(eligible, rejected)`)** | **Partial / Deficient** (`max_detour` and `open_now=False` not hard-filtered; reasons discarded) | Automated only | Must implement pure 3-valued Stage 3 filter in v2 |
| **6-Factor Travel-Only Base Score `B` + Category Strategies** | **Absent** (monolithic 7-factor + `diet_bonus` uniform across all categories) | N/A | Must build fresh per `ALG-1` |
| **Unified Interest Profile (`user_interests`, 2-Level Taxonomy)** | **Absent** (flat `UserPreference.categories` string list only) | N/A | Must build fresh in v2 Phase 6 |
| **In-App Learning (Decay, Caps, Dedupe, Separate Negative Penalty)** | **Absent** (un-decayed, un-capped `±0.10/+0.12` feedback sum) | N/A | Must build fresh in v2 Phase 7 |
| **Cosine Similarity `I` & Confidence-Scaled `α` / `β_eff`** | **Absent** | N/A | Must build fresh in v2 Phase 8 |
| **Best-POI Confidence, Winner Margin & Lifecycle Table** | **Absent** (mobile cooldown + announced-ID set only) | N/A | Must build fresh in v2 Phase 8 & 10 |
| **Offline Evaluation Harness (Profiles A–D, NDCG/Precision/MRR)** | **Absent** | N/A | Must build fresh in v2 Phase 8.9 |
| **Stopovers Preserving Original Destination** | Implemented (backend `JourneyService` + Flutter `JourneyNotifier`) | Partial (emulator/automated; multi-stop road test incomplete) | Rebuild with **transactional** reroute swap + cheapest insertion |
| **Voice STT & TTS (Native Android)** | Implemented (`MainActivity.kt` `MethodChannel`), default continuous hands-free loop | Yes (OPPO A52 — uncovered `0.0f` confidence & mic/TTS collision issues) | Rebuild cleanly: Mode A proactive TTS + Mode B push-to-talk + text fallback; hands-free OFF by default |
| **Voice Confirmation Gate Before Journey Mutations (R12)** | **Missing / Violated** (`addStop`, `skipStop`, `clearDestination` execute immediately) | N/A | Mandatory in v2 Phase 9.4 & 11.1 |
| **Firebase RS256 Auth, Guest Mode, Sync, Export & Deletion** | Implemented & live-verified on Render + Neon | Automated + live backend smoke test | Auth verifier & data-deletion cascade patterns reusable after audit |
| **External Social Integrations (Share-to-RouteWise, Exports, YouTube/IG/FB)** | **Absent** (no `ACTION_SEND` intent, no connectors, no per-purpose consent) | N/A | Optional Phase 12 enhancement (disabled by default) |
| **Persistent Google SKU / Matrix Element Usage Guard** | **Absent** (`RequestBudgetGuard` is in-memory only; `usage_counters` DB table unused) | N/A | Mandatory in v2 Phase 4.3 |

