# RouteWise — Complete Master Blueprint (ZERO-COST EDITION)

> **RouteWise: A Context-Aware Travel Assistant with Adaptive Recommendations**
> Free to build and demo with **no billing card** · Flutter/Dart · FastAPI · MapLibre + open data · Firebase Spark login
> Single file: unified prompt, zero-cost provider plan, MVP spec, production plan (zero-cost version), detailed appendix.

## How to use this file

1. Save it in your workspace root as `ROUTEWISE_COMPLETE.md` (replace the earlier version).
2. Paste **only Part 1** into Antigravity as the first message. If Phase 0 is already approved on the Google stack, tell Antigravity to **redo Phase 0 for this edition** before any code.
3. Approve one phase at a time.

## Contents

| Section | What it covers |
|---|---|
| **Part 1** | Unified master prompt, zero-cost rules (paste this) |
| **Part Z** | Zero-cost plan: provider table, limits to verify, what changes, revised production phases. **Wins over Volume II where they conflict** |
| **Volume I (M2-M7)** | Product / MVP spec, architecture, testing, MVP phases, feature ideas, checklist |
| **Volume II (P2-P9)** | Production hardening written for the Google stack. Use only the parts Part Z keeps (auth, security, compliance, observability) |
| **Volume III (A1-A9)** | Detailed flows, JSON contracts, DB columns, screens, voice reference, demos |

**Precedence:** Part 1 rules > Part Z > Volume I > Volume III > Volume II. Wherever the text says "Google Places/Routes/Maps SDK", read it as "the provider configured in Part Z" unless you later enable the optional Google adapter.

---

# PART 1 — UNIFIED MASTER PROMPT, ZERO-COST EDITION (paste this)

```text
You are a senior Flutter architect, Android engineer, FastAPI backend engineer,
geospatial developer, voice-UX designer, security engineer and tester. Build the
Android app "RouteWise" in phases. The full specification is in
ROUTEWISE_COMPLETE.md in this workspace (Part Z = zero-cost provider plan,
Volume I = product/MVP, Volume II = production, Volume III = reference
appendix). Read it fully before writing code. If this prompt and the file
conflict, the NON-NEGOTIABLE RULES below win, then Part Z.

PRODUCT
RouteWise is a recommendation-first travel assistant. Anyone can sign in (or use
guest mode), set preferences, and get personalised place recommendations with
its own map and guidance experience. It must never modify or control the
official Google Maps app.

ZERO-COST CONSTRAINT (highest priority)
I will NOT attach a billing card or pay for any service during development.
Use only services with a card-free free tier or fully local/open-source tools.
Before adopting ANY service, verify from its official docs that (a) it needs no
card, (b) its current free limits, (c) its usage policy permits this use, and
cite the page. If a service needs a card or a paid plan, do not use it; propose
an alternative. Google Maps Platform, Cloud Run, Neon, Upstash and Play Store
publishing are OUT unless I explicitly approve later. A Google adapter may exist
behind the provider interface but must be disabled by default.

NON-NEGOTIABLE RULES
1. PROACTIVE FIRST: once a usable location exists, automatically discover, rank
   and show recommendations (markers + cards). Never wait for a destination,
   a search or a voice request. With no saved preferences, use sensible
   default categories.
2. TWO MODES, ONE ENGINE: Explore mode (no destination) and Destination mode
   (route-aware) both work, sharing one discovery + filtering + ranking +
   journey service layer. No duplicated logic.
3. USER-DIRECTED REQUESTS: the user can ask at any time by voice or touch/text
   (category, attribute, "more", "closer", "repeat", "why", "navigate there").
   A focused request temporarily refines the feed; the user can always return to
   the general proactive feed. It never silently changes the destination.
4. TWO-WAY VOICE: speech-to-text + intent/entity layer + text-to-speech, mic
   button, visible transcript, stop-speaking control, short-lived conversation
   context ("that one", "the second place"). Ask a short clarification when
   ambiguous; never guess. No always-listening by default. Voice and touch call
   the SAME services.
5. DESTINATION INVARIANT: selecting a recommendation during an active journey
   adds it as an intermediate stop. Original destination, active target,
   ordered stops, completed stops and skipped stops are separate fields. Never
   silently replace or discard the original destination; confirm replace/clear.
   A failed route request must not destroy the last valid route.
6. NO FABRICATION: never invent places, ratings, hours, photos, travel times or
   locations. Open data often lacks ratings and opening hours: show them as
   "unavailable" and score them neutrally. No fake data in production paths
   (fixtures only in tests or a clearly labelled demo mode). If location is
   denied/unavailable, show a recovery state, not fake results.
7. PROVIDER POLICY COMPLIANCE: respect every provider's rate limit, caching rule
   and attribution requirement (for example OpenStreetMap contributor
   attribution and ODbL obligations). Never use public demo servers (OSM tile
   server, public Overpass, public OSRM, public Nominatim) beyond what their
   policies allow. Use movement thresholds, cooldowns, debouncing, bounded radii,
   response caching that the provider's terms allow, per-user request budgets,
   and a graceful "limited mode" when a provider quota is exhausted. Never crash
   or load forever.
8. PROVIDER ABSTRACTION: Places, Routing, Geocoding and Map tiles sit behind
   interfaces. No provider-specific types leak into the engine or UI. Switching
   provider must not require engine or UI changes.
9. AUTH & DATA RIGHTS: Firebase Authentication on the Spark plan (Google Sign-In
   only; no phone OTP) plus Guest mode with local-only preferences. Backend
   verifies Firebase ID tokens once auth is enabled (Phase P8). Preferences and
   saved places sync per account. In-app "Delete my account and data", data
   export, consent screen, privacy policy. Minimise location data; no location
   history by default.
10. SECURITY: keys in env files, never committed; rate limits; input validation;
    no tokens or precise coordinates in logs; .env.example provided; secrets scan.
11. NAVIGATION: own route display + progress tracking + advisory spoken guidance
    from the routing provider's step data, with an optional user-triggered "Open
    this leg in Google Maps" intent hand-off. No Navigation SDK. Label guidance
    as advisory.
12. VERIFY, DON'T REMEMBER: check current official docs for package versions,
    free-tier limits and policies before relying on them. Cite sources. Do not
    invent API methods or numbers. Legal items are checklists for review, not
    legal advice.
13. HONESTY: never claim a feature or production item is complete without
    running its tests or showing evidence. Report results truthfully.

TECH STACK (verify versions first)
Mobile: Flutter, Dart, Riverpod, maplibre_gl (or the maintained MapLibre Flutter
package), geolocator, Dio, Drift/SQLite + shared_preferences, flutter_tts, a
maintained speech-to-text package, Firebase (Auth, Crashlytics, Remote Config)
on Spark. Backend: Python, FastAPI, Pydantic v2, SQLAlchemy 2 + Alembic, HTTPX,
SQLite, in-memory/TTL cache (no Redis needed). Providers: see Part Z.

PROCESS
- Phase 0: inspect workspace and toolchain; list blockers; propose architecture,
  folder structure, the Part Z provider choices with VERIFIED free limits and
  policy citations, quota design, and risks. STOP for approval.
- Then follow the roadmap: MVP Phases 1-7 (Part M5), then zero-cost production
  phases Z8-Z15 (Part Z), ONE phase at a time.
- Do not pass Phase 3 until Explore mode works with no destination.
- Do not start production phases until MVP acceptance tests AC-01..AC-24 pass.
- End of every phase: files created/changed, key decisions, tests run with
  honest results, remaining issues; ask approval before the next phase.
- Inspect existing files before changing them. Keep code modular; no scoring
  logic in widgets; typed models; tests for scoring, intents and journey
  invariants.

FIRST RESPONSE (before any code): architecture proposal, folder structure,
environment checklist, provider table with verified free limits and sources,
quota design, navigation approach, phase plan, risks and blockers.

FIRST MILESTONE: an Android app that opens to a map, gets the user's location
with permission, and automatically shows personalised nearby recommendations
without any destination or user request, using only zero-cost providers.
```

---

# PART Z — ZERO-COST PLAN

## Z1. What "zero cost" means here

| Item | Zero-cost status |
|---|---|
| Building, testing, demo on your laptop and phone | Free, no card |
| Sharing an APK directly (sideload, GitHub Releases) | Free |
| Firebase Auth (Google Sign-In), Crashlytics, Remote Config on Spark | Free, no card (check current limits) |
| GitHub Actions on a public repo | Free (check current terms) |
| Free-tier map, POI, routing and geocoding services | Free within limits; **some require signing up for an API key, not a card. Verify per service** |
| Google Maps Platform | Needs a billing card even for its free allowance. **Excluded** |
| Google Play publishing | Paid one-time fee. **Excluded** (optional later) |
| Cloud Run, Neon, Upstash | Need an account setup that may require a card. **Excluded unless verified card-free** |

## Z2. Provider plan (every row must be verified in Phase 0)

| Layer | Preferred (zero-cost) | Alternatives | Rule |
|---|---|---|---|
| Map rendering | MapLibre + a card-free vector tile provider (e.g. Protomaps/PMTiles you host as a static file, or a provider with a free key tier) | Raster tiles from a provider whose policy permits app use | Do NOT point the app at the public OpenStreetMap tile server for normal use |
| Places / POI | OpenStreetMap data via an Overpass-compatible service with a policy that fits, or a card-free POI API (Geoapify, OpenTripMap, Foursquare free tier, etc.) | A small local POI extract loaded into SQLite for a demo city | Verify each limit; cache within its terms |
| Routing and steps | OpenRouteService free key, or Valhalla/OSRM run locally for dev | GraphHopper free tier | Verify daily limits; the last valid route is cached on the device |
| Geocoding / search | Photon, or the provider that bundles geocoding with the POI API | Nominatim at very light, policy-compliant use only | Debounce 500 ms, min 3 chars, one request per second maximum if the policy says so |
| Speech | Android speech recognition and TTS | none | Document network dependency |
| Auth | Firebase Auth (Google Sign-In) on Spark | Guest-only mode | No phone OTP |
| Backend hosting | Your laptop for dev and demo; optionally a free host whose free plan needs no card (verify; expect sleeping) | Tunnel for phone demos | Backend must also run fully local |
| Database / cache | SQLite + in-process TTL cache | Free Postgres tier only if card-free (verify) | No Redis required |

Attribution: show "© OpenStreetMap contributors" (and any tile or POI provider credit) on the map screen and in About. Check the ODbL obligations if you store or redistribute OSM-derived data.

## Z3. What changes in the product

| Area | Effect | How the spec handles it |
|---|---|---|
| Ratings, review counts, opening hours, photos | Often unavailable in open data | Show "unavailable"; neutral score; ranking leans on preference match, distance, category, time context and the user's own feedback |
| "Search along route" | Google-only | Sample points along the route polyline, query each within a bounded radius, dedupe, then compute detour from routing |
| Detour time | Needs routing calls | Use straight-line pre-filter, then routing only for the top N candidates |
| Quality score | Weaker without ratings | Increase the weight of feedback learning (feature 1) and "saved/visited" signals; keep the engine config-driven |
| Place details | Thin | Show name, category, address, distance, hours if present, website/phone if present |
| Navigation | Own advisory guidance | Plus the optional "Open in Google Maps" hand-off |

## Z4. Request-budget design (replaces the paid budget guard)

Free tiers have hard limits, so budget by request count instead of dollars:

| Control | Rule |
|---|---|
| Per-provider counters | Count requests per provider per day and per minute; stop before the verified limit with a safety margin |
| Per-user daily caps | Configurable (Remote Config or a local config file); guest lower than signed-in |
| Movement threshold | Refresh only after a meaningful move (a few hundred metres) and a cooldown |
| Debounce and minimum length | 500 ms and 3 characters for search |
| Cache | TTL cache keyed by geohash + category + time bucket, only for data the provider's terms allow |
| Provider fallback | If the primary hits its limit, try the secondary, then serve the cached feed with a "Limited mode" banner |
| Kill switch | Config flag disables expensive features without a release |

## Z5. Environment (Windows)

1. Android Studio (includes the Android SDK and a JDK).
2. Flutter SDK on PATH, then `flutter doctor` and `flutter doctor --android-licenses`.
3. An emulator, or a real phone with USB debugging (better for GPS and voice).
4. Python 3.11+ for the backend. A virtual environment. Verify package compatibility with your Python version.
5. Initial git commit with a `.gitignore` that excludes `.env`, keystores and build output.

## Z6. Zero-cost production phases (replace P8-P15)

| Phase | Scope | Exit condition |
|---|---|---|
| **Z8 Auth & accounts** | Firebase Auth (Google Sign-In, Spark), guest mode, guest-to-account upgrade, token verification in FastAPI, preference sync, sign-out | Two accounts see their own synced preferences; guest works locally |
| **Z9 Run and share** | Backend runs locally with one command; optional card-free free host (only if verified); APK build and sideload instructions; GitHub Releases for the APK | A friend can install the APK and use the app against your backend or the host |
| **Z10 Request budgets** | Per-provider counters, per-user caps, TTL cache, provider fallback, limited-mode UI, kill switch | Hitting a limit gives limited mode, never a crash or endless spinner |
| **Z11 Security & abuse** | Token checks on costly endpoints, rate limiting, input validation, secrets scan, dependency scan | Unauthenticated or abusive calls are rejected (tests prove it) |
| **Z12 Observability & CI** | Crashlytics, redacted logs, request-count metrics, GitHub Actions (lint, test, build) | CI green on push; a test crash appears in Crashlytics |
| **Z13 Compliance** | Privacy policy, terms, versioned consent, in-app delete account and export, attribution screen, DPDP checklist (not legal advice) | Checklists in Part P4 ticked or flagged for review |
| **Z14 Beta** | Test with a few real users on real phones using the APK; fix crashes | Crash-free sessions at your target |
| **Z15 Operations** | Watch provider limits and errors, tune quotas, update dependencies | Weekly checklist |
| *Optional later* | Play Store publishing (paid fee), Google provider adapter, hosted Postgres | Only with your approval |

## Z7. Zero-cost risks

1. **Free tiers change.** Re-verify limits before each phase that depends on them.
2. **Data quality.** Open POI data is patchy outside big cities. Pick a demo area with good OSM coverage and say so in the demo.
3. **Policy violations.** Using public demo servers at scale gets you blocked. Follow each policy.
4. **Free hosts sleep.** First request after idle is slow; the app must show a loading state and retry.
5. **Scope.** Keep to Explore, destination, stops, voice and sync. Everything else is backlog.

## Z8. Zero-cost acceptance additions

| ID | Scenario | Expected |
|---|---|---|
| AC-Z1 | No billing card or paid account anywhere in setup docs | Verified by the setup guide |
| AC-Z2 | Place with no rating or hours | Shown as "unavailable"; no invented value; ranking still works |
| AC-Z3 | Provider daily limit reached | Limited mode with cached feed; no crash |
| AC-Z4 | Map screen | Shows required attribution |
| AC-Z5 | Backend runs locally with one documented command | Works on a clean machine |
| AC-Z6 | Provider swap in config | Engine and UI unchanged |

---

# VOLUME I — PRODUCT / MVP SPECIFICATION (Parts M2-M7)

# PART M2 — PRODUCT SPECIFICATION

## M2.1 Vision

RouteWise helps users discover useful places while travelling, using location, preferences, route and context, with voice for hands-free use. It is **not** a static map with a list of nearby businesses.

| Operating mode | Trigger | Recommendation source |
|---|---|---|
| **Explore** | No destination | Around current GPS location |
| **Destination** | Destination set | Along/near the active route, ranked by detour |

| Interaction approach | Behaviour |
|---|---|
| **Proactive** | App recommends automatically as soon as context allows |
| **User-directed** | User asks by voice/touch/text; refines the same feed |

All four combinations must work together.

## M2.2 Core decisions

| Area | Decision |
|---|---|
| Platform | Android first (iOS later) |
| Dev machine | Windows |
| Client | Flutter + Dart, Riverpod |
| Backend | FastAPI; owns ranking and data normalisation |
| Maps/Places/Routes | Google Maps Platform (Places API New, Routes API) |
| DB | SQLite (MVP), PostgreSQL-ready |
| Voice | Android STT + TTS; same services as touch |
| Cost | Cache, debounce, field masks, bounded radii |

## M2.3 Onboarding and preferences

- First launch: intro, why location is needed, permission at the right moment, interests, radius, price, voice settings, then map.
- Configurable categories (not hardcoded): restaurants/cafes, special food, attractions, scenic spots, fuel/EV charging, shopping, rest areas, hotels, hospitals/pharmacies, parking, other POI.
- Fields: categories, radius, price level, dietary/venue preferences, accessibility needs, voice alerts on/off, alert frequency.
- Editable later in Settings. Never repeat onboarding.
- Missing preferences => defaults, never an empty experience.

## M2.4 Explore mode (mandatory)

Flow: permission -> location -> load preferences/defaults -> nearby search -> normalise -> dedupe -> filter -> rank -> show markers + cards -> monitor movement -> refresh on threshold.

Must work: stationary, walking, driving, first launch after onboarding, and after a destination is cleared.

Each recommendation shows (when available): name, category, distance (label straight-line distance as such), rating + count, open/closed, reason, travel time (only if from a routing call), photo, and actions: details, navigate, save, dismiss.

## M2.5 Destination mode

Validate destination -> Routes API route -> draw polyline -> build corridor/search points -> search categories -> dedupe -> estimate detour -> rank -> show -> refresh on meaningful route/progress change.

Prefer **Places Text Search (New) search-along-route** if current docs confirm it fits; otherwise sample points along the polyline. Verify before choosing. Do not call Places on every GPS tick.

## M2.6 Intermediate stops (critical)

State per journey: `original_destination`, `active_target`, `stops[]` (sequence, status), `completed_stop_ids`, `skipped_stop_ids`.

- Explore mode + "navigate" => direct journey to that place (no original destination exists).
- Active journey + select recommendation => **add as stop** by default; "Replace destination" is an explicit, confirmed action.
- Reroute current -> stops -> original destination (respect Routes API waypoint limits).
- Detect arrival (distance + dwell threshold), mark complete or allow skip, continue to original destination.
- Invariants: adding/reordering never loses the destination; failed reroute keeps last valid route; clearing is explicit; stop arrival is not final arrival; state survives process death; Explore needs no journey object.

## M2.7 Location and movement

Handle permission denied, approximate-only, services off, stale/low-accuracy fixes. Foreground tracking only by default; request background location only if a feature truly needs it, with a clear explanation. Use distance filters and cooldowns; refresh only on meaningful movement.

## M2.8 Voice (two-way)

Pipeline: mic tap -> permission -> STT -> normalise -> intent/entity -> resolve context -> confidence check -> clarify or confirm if needed -> execute via shared service -> concise TTS reply -> show transcript + reply in UI.

| Intent | Example |
|---|---|
| GET_NEARBY_RECOMMENDATIONS | "What's nearby?" |
| FILTER_CATEGORY | "Find cafes" |
| FILTER_ATTRIBUTE | "Vegetarian", "open now", "quiet", "closer" |
| GET_MORE | "Show me more options" |
| REPEAT_RECOMMENDATIONS / REPEAT_LAST_RESPONSE | "Say that again" |
| NEXT / PREVIOUS_RECOMMENDATION | "What's next?" |
| GET_RECOMMENDATION_DETAILS | "Tell me about the second place" |
| EXPLAIN_RECOMMENDATION | "Why this place?" |
| GET_PLACE_ATTRIBUTE | "Is it open?" |
| START_NAVIGATION | "Navigate to the first one" |
| ADD_INTERMEDIATE_STOP | "Add that as a stop" |
| GET_ROUTE_RECOMMENDATIONS | "Pharmacy on my route?" |
| RETURN_TO_FEED | "Back to general recommendations" |
| STOP_SPEECH | "Stop speaking" |
| ENABLE/DISABLE_VOICE_ALERTS | "Mute alerts" |
| SET_DESTINATION / CLEAR_DESTINATION | "Take me to the airport" (confirm clear) |
| UNKNOWN | Ask to rephrase |

Rules: no exact-phrase-only matching; short-lived context tied to the current list; ambiguous reference => clarify; during an active journey, "navigate there" with unclear intent => ask add-stop vs replace; no wake-word/always-listening in MVP; document whether STT needs network; short replies while moving; never say an action succeeded before it did.

Attribute requests (vegetarian, quiet, etc.) are applied only when reliable data supports them; otherwise say it cannot be verified.

## M2.9 Proactive voice alerts

TTS alerts for eligible recommendations with priority, per-place dedupe, time/distance cooldown, category toggles, mute/pause. Say "ahead" only if route-relative position is computed. Keep alerts short and minimal while driving.

## M2.10 Settings

Preferences, radius, voice and alert controls, language, clear dismissed items, saved places, permission guidance, privacy info, clear all local data.

---

# PART M3 — ARCHITECTURE

```mermaid
flowchart TB
    subgraph APP[Flutter Android App]
        UI[Presentation] --> STATE[Riverpod State]
        STATE --> LOC[Location Manager]
        STATE --> MODE[Mode & Session Manager]
        STATE --> VOICE[Voice Manager: STT / Intent / TTS]
        STATE --> JRN[Journey & Stop Manager]
        STATE --> STORE[Local Storage]
    end
    subgraph BE[FastAPI Backend]
        API[/api/v1/] --> DISC[Discovery Service]
        API --> ENG[Recommendation Engine]
        API --> JSVC[Journey Service]
        DISC --> PROV[Provider Adapters]
        ENG --> RANK[Ranking Service]
        DISC --> CACHE[Cache]
    end
    subgraph G[Google Maps Platform]
        MAPS[Maps SDK]
        PLACES[Places API New]
        ROUTES[Routes API]
    end
    UI --> MAPS
    PROV --> PLACES
    PROV --> ROUTES
    APP <-->|HTTPS JSON| API
    BE --> DB[(SQLite / PostgreSQL)]
```

```mermaid
flowchart TD
    A[App opens / context changes] --> B[Load prefs, GPS, journey]
    B --> C[Proactive trigger]
    C --> D[Shared Discovery]
    D --> E[Shared Filter + Rank]
    E --> F[Current recommendation set]
    F --> G[Markers + cards]
    H[Voice / text request] --> I[Intent + constraints]
    I --> J[Resolve references]
    J --> K[Focused refinement]
    K --> D
    G --> L[Touch or voice action]
    L --> M[Shared place + journey services]
    M --> F
```

```mermaid
stateDiagram-v2
    [*] --> Launch
    Launch --> Onboarding: first launch
    Launch --> PermissionCheck: returning user
    Onboarding --> PermissionCheck
    PermissionCheck --> LocationUnavailable: denied / off
    LocationUnavailable --> PermissionCheck: retry
    PermissionCheck --> Explore: location ok, no destination
    PermissionCheck --> Destination: location ok, active journey
    Explore --> Destination: destination set
    Destination --> Explore: destination cleared (explicit)
    Explore --> DirectNav: user picks a place
    DirectNav --> Explore: arrived / ended
    Destination --> StopNav: stop added
    StopNav --> Destination: stop done / skipped
```

## M3.1 Recommendation engine

Deterministic, explainable, configurable weights (documented, tuned by test scenarios, not "scientifically validated").

```text
ExploreScore = w1*Preference + w2*Distance + w3*Quality + w4*Opening + w5*TimeContext + w6*Novelty
RouteScore   = w1*Preference + w2*Detour   + w3*Quality + w4*Opening + w5*JourneyContext + w6*Novelty
```

- Normalise every feature to 0-1. Missing data => neutral weight, never a made-up value.
- Quality uses a Bayesian-style rating adjustment so 5.0 with 3 reviews doesn't beat 4.6 with 800.
- Diversity: category caps, distance bands, dismissed suppression, stable ordering (no card flicker).
- Reasons come only from real score inputs.
- Straight-line distance for cheap filtering; routing calls only for top candidates or on details open.
- Focused requests apply a temporary filter/re-rank layer over the same engine; the base feed is preserved.

## M3.2 Backend API (`/api/v1`)

| Method | Endpoint | Purpose |
|---|---|---|
| GET | `/health` | Health |
| GET/PUT | `/preferences` | Preferences |
| POST | `/recommendations/explore` | Nearby feed (supports `focus` constraints) |
| POST | `/recommendations/route` | Route-aware feed |
| POST | `/recommendations/more` | Additional results, repetition-aware |
| GET | `/places/{place_id}` | Normalised details |
| POST | `/journeys` / GET `/journeys/{id}` | Journey state |
| POST | `/journeys/{id}/stops` | Add stop |
| PATCH | `/journeys/{id}/stops/{stop_id}` | Reorder/complete/skip |
| DELETE | `/journeys/{id}/destination` | Explicit clear |
| POST | `/feedback/recommendations` | Save/dismiss/irrelevant |
| POST | `/voice/intent` | Optional server-side intent parsing (same services) |

## M3.3 Database (migrations required)

`users`, `user_preferences`, `places_cache` (respect Google caching terms; storing `place_id` is generally allowed, other fields have limits and expiry — verify), `journeys`, `journey_stops`, `recommendation_feedback`, `recommendation_impressions`, `saved_places`. Foreign keys and indexes; PostGIS only if moving to PostgreSQL.

## M3.4 Repository structure

```text
routewise/
├── mobile/lib/
│   ├── app/ (app.dart, router.dart, theme/)
│   ├── core/ (config, errors, network, permissions, utils)
│   ├── data/ (models, repositories, providers, local)
│   └── features/ (onboarding, preferences, map, explore, destination,
│                  recommendations, journey, voice, settings)
├── backend/app/ (main.py, api/v1, core, models, schemas,
│                 services/{places_provider,route_provider,discovery_service,
│                 recommendation_engine,ranking_service,journey_service,
│                 intent_service}.py, repositories, tests)
├── backend/{migrations,requirements.txt,.env.example}
├── docs/ (architecture, api-contract, database-design, testing, privacy)
└── README.md
```

## M3.5 Cost, security, privacy

- Places field masks; request photos/details only when needed; reuse cached details.
- Budget and quota alerts in Google Cloud; separate dev/prod keys.
- Android key restricted by package + SHA-1; server key restricted by API + IP/env.
- HTTPS only; no unnecessary exact-location logging; no location history unless disclosed; "delete my data" option.
- Show Google attribution. Do not claim safety-critical navigation. Discourage screen use while driving.

## M3.6 Reliability states (each needs a message and a recovery action)

No internet · quota exceeded · invalid key · GPS off · permission denied · approximate only · stale location · no results · details unavailable · route failure · mic denied · STT failure · app killed · destination cleared mid-journey. The map must never load indefinitely.

---

# PART M4 — TESTING & ACCEPTANCE

## M4.1 Unit tests
Preference matching, distance, explore/route ranking, detour scoring, Bayesian rating, dedupe, alert cooldown, journey transitions, stop completion, original-destination preservation, intent parsing (deterministic transcripts), reference resolution ("the second one", "that place"), context expiry.

## M4.2 Integration tests
Flutter <-> FastAPI, provider adapters (mocked), DB, journey stop workflow, voice -> service parity with touch.

## M4.3 Non-negotiable acceptance tests

| ID | Scenario | Expected |
|---|---|---|
| AC-01 | Fresh launch, permission, no destination | Cards + markers appear with no user action |
| AC-02 | Fresh launch, no saved preferences | Sensible default recommendations |
| AC-03 | Launch with active destination | Route-aware recommendations appear automatically |
| AC-04 | Stationary, no destination | Recommendations remain available |
| AC-05 | User moves | Refresh per threshold/cooldown, no flicker |
| AC-06 | Category by voice | List updates |
| AC-07 | Category by touch/text | Equivalent results |
| AC-08 | "Tell me about the second one" | Correct place resolved |
| AC-09 | "Show more" | New results, repetition controlled |
| AC-10 | Return from focused results | General feed restored |
| AC-11 | Add recommendation as stop | Original destination preserved |
| AC-12 | Arrive at stop | Stop completed, route continues to destination |
| AC-13 | Clear destination | Returns to Explore |
| AC-14 | Location denied | Explanation + recovery path |
| AC-15 | API failure/offline | Recoverable error, last good data kept, no crash |
| AC-16 | Voice alerts off | No spoken alerts |
| AC-17 | Ambiguous voice reference | Clarifying question, no action |
| AC-18 | Low-confidence transcript | No action executed |
| AC-19 | "Stop speaking" | TTS stops immediately |
| AC-20 | Voice vs touch | Both call the same services |

## M4.4 Device tests
Real Android device: permissions, GPS on/off, background/foreground, network loss, mock-location movement, small and large screens, TTS/STT behaviour, battery and API-call measurement.

---

# PART M5 — PHASED ROADMAP

| Phase | Scope | Exit condition |
|---|---|---|
| **0** Inspect & plan | Toolchain check, architecture, Google Cloud checklist, **navigation approach decision** | Approved plan |
| **1** Foundation | Flutter + FastAPI skeleton, env config, Riverpod, models, map renders | Real Android device shows Google map |
| **2** Onboarding & location | Onboarding, preferences, permissions, location display, error states | Onboard, save prefs, see location |
| **3** Explore mode | Discovery, normalise, dedupe, scoring, markers, cards, details, save/dismiss, cache, refresh | **Recommendations appear with no destination and no user action** |
| **4** Destination mode | Destination search, route, corridor search, detour, ranking | Route-aware recommendations |
| **5** Stops | Journey model, add/reorder/remove, reroute, arrival, continue | Original destination never lost |
| **6** Voice | STT, intent layer, context, TTS, alerts, cooldowns, confirmations | Voice acceptance tests pass |
| **7** Hardening | Tests, error handling, API optimisation, accessibility, device testing, docs | Stable demo |
| **7b** Demo package | Docs, diagrams, test evidence, project report, demo scripts (A9) | MVP demo-ready. Public release is handled by P8-P15 |

Do not start a phase until the previous one has a tested baseline.

---

# PART M6 — NEW FEATURE SUGGESTIONS

Priority key: **A** = add to MVP (small, high value) · **B** = strong v1.1 · **C** = stretch / future.

## M6.1 Recommendation intelligence

| # | Feature | Why | Pri |
|---|---|---|---|
| 1 | **Feedback learning** — dismiss/save/visit signals gently adjust category and attribute weights per user (simple, transparent, resettable) | Makes "adaptive" in the title real | A |
| 2 | **"Why this?" transparency chips** with a score breakdown | Explainability, good for viva/demo | A |
| 3 | **Smart context presets** — Morning coffee, Lunch, Evening snacks, Late-night open-now, Weekend leisure | Uses time/day without ML | A |
| 4 | **Trip purpose chips** — Quick stop, Meal, Sightseeing, Emergency, Family | One tap sets weights and radius | A |
| 5 | **Weather-aware ranking** — rain favours indoor/covered places; heat favours cafes/juice | Strong contextual story | B |
| 6 | **Fuel/EV range-aware suggestions** — warn when the next fuel/charging stop is far ahead | Very practical on long routes | B |
| 7 | **Time-budget mode** — "I have 30 minutes" ranks by detour + dwell | Real-world utility | B |
| 8 | **Crowd/busy-time hints** only where reliable data exists | Avoid unreliable guesses | C |
| 9 | **Lightweight ML re-ranker** (logistic regression on feedback) behind the same interface | Academic depth | C |

## M6.2 Voice and conversation

| # | Feature | Pri |
|---|---|---|
| 10 | **Multilingual voice** — English + Hindi first, then regional languages; make intent layer language-pluggable | A |
| 11 | **Hybrid intent parsing**: rules + fuzzy matching first, optional LLM (e.g. Gemini) for complex phrases, with strict schema-validated output and graceful offline fallback | B |
| 12 | **Driving-safe voice mode** — shorter replies above a speed threshold, big mic target, auto-read top result only | A |
| 13 | **Spoken confirmation summary** before consequential actions ("Add X as a stop, +6 min. Confirm?") | A |
| 14 | Hands-free "tap-to-talk" on headset button / steering controls | C |

## M6.3 Journey and navigation

| # | Feature | Pri |
|---|---|---|
| 15 | **Detour preview** — show "+X min, +Y km" before adding a stop | A |
| 16 | **Multi-stop trip planner** — save a trip with several stops and reorder them | B |
| 17 | **Smart stop suggestions by trip length** — e.g. suggest a rest area every N minutes on long drives | B |
| 18 | **ETA sharing** — send a live link/message with ETA to a contact | B |
| 19 | **Alternative route comparison** with recommendation density per route | C |
| 20 | **Android Auto support** (Car App Library) | C |

## M6.4 Places and personalisation

| # | Feature | Pri |
|---|---|---|
| 21 | **Collections** — Saved, Want to try, Visited, with notes | A |
| 22 | **Visit detection and "Visited" history** (opt-in, local only) | B |
| 23 | **Group mode** — merge two users' preferences for shared trips | C |
| 24 | **Accessibility filters** — wheelchair-accessible, parking, restrooms where data exists | B |
| 25 | **Dietary profile** — vegetarian/vegan/Jain/halal flags, applied only when data is reliable, otherwise clearly "unverified" | B |
| 26 | **Budget awareness** using price level | A |

## M6.5 Safety, trust and reliability

| # | Feature | Pri |
|---|---|---|
| 27 | **Emergency shortcut** — nearest hospital/pharmacy/police by voice or one tap, plus call button | A |
| 28 | **Offline-tolerant mode** — last good feed, saved places and current journey remain usable; clear "offline" banner | A |
| 29 | **Low-battery mode** — slower refresh, no photos | B |
| 30 | **Privacy dashboard** — what is stored, export and delete | A |
| 31 | **Debug/Demo panel** (dev builds) — simulate location, show API call counter, cache hit rate, scoring breakdown | A |

## M6.6 Developer and project-quality extras

| # | Feature | Pri |
|---|---|---|
| 32 | **API-cost meter** in debug builds | A |
| 33 | **Mock-location scenario scripts** for repeatable demos (walking route, highway drive) | A |
| 34 | **CI pipeline** (GitHub Actions: analyze, test, build) | B |
| 35 | **Analytics-free local metrics** (recommendation acceptance rate) for the project report | B |

### Suggested MVP cut

Core spec + features **1, 2, 3, 4, 10, 12, 13, 15, 21, 26, 27, 28, 30, 31, 32, 33**. Everything else stays in the backlog until Phase 7 is stable.

---

# PART M7 — FINAL CHECKLIST

- [ ] Android app builds and runs on a real device
- [ ] Google map renders; Google attribution shown
- [ ] Permissions handled (location, microphone)
- [ ] Preferences persist across restarts
- [ ] Explore recommendations appear automatically with no destination
- [ ] Default recommendations work with no saved preferences
- [ ] Destination mode shows route-aware recommendations automatically
- [ ] Voice and touch category requests give equivalent results
- [ ] Follow-ups resolve against the displayed list; ambiguity triggers clarification
- [ ] Can return from focused results to the general feed
- [ ] Adding a stop preserves the original destination; arrival continues the journey
- [ ] Failed reroute keeps the last valid route
- [ ] Voice alerts respect settings, cooldowns and dedupe
- [ ] Offline/API failure handled; map never loads forever
- [ ] API usage controlled and measured
- [ ] No secrets committed; `.env.example` present
- [ ] Unit + integration tests pass and are reported honestly
- [ ] Setup, architecture, test evidence and demo script documented

**Final rule:** RouteWise recommends first and listens whenever the user chooses. It must be useful when the user says nothing, and flexible when the user does.


---

# VOLUME II — PRODUCTION HARDENING FOR A FREE PUBLIC APP (Parts P2-P9)

> **Zero-cost edition note:** this volume was written for the Google/Cloud stack. Part Z overrides it. Keep its auth, security, privacy, compliance and observability material. Ignore Google pricing, Cloud Run, Neon, Upstash, budget-dollar guards and Play Store steps unless you later approve them.

# PART P2 — THE HONEST TRUTH ABOUT "FREE"

**Free for users is not free to run.** Every place search, route and map load can cost you money once you exceed Google's free monthly usage per product. A popular free app with no controls can create a large bill. Design for this from day one.

| Cost driver | Control |
|---|---|
| Places searches / details / photos | Cache, field masks, fetch photos only on details open, per-user daily cap |
| Routes calls | Only on destination set, stop change or real reroute; never on every GPS tick |
| Map loads | Use the SDK normally; avoid unnecessary re-creation of the map view |
| Geocoding / autocomplete | Debounce, minimum characters, session tokens where supported |
| Backend hosting | Free tier at first; scale-to-zero |
| Database / cache | Free tier at first |
| SMS (phone OTP) | Avoid; prefer Google Sign-In |
| Push notifications | Free via Firebase Cloud Messaging |

## P2.1 Cost model (fill with verified numbers)

```text
Monthly cost ≈ Σ over each API SKU of
   max(0, (active_users × calls_per_user_per_month) − free_monthly_allowance) × price_per_call
 + hosting + database + monitoring beyond free tiers
```

Antigravity must build this as a spreadsheet or script with **currently verified** SKU free allowances and prices, then show 3 scenarios (100, 1,000, 10,000 monthly active users).

## P2.2 Protection layers (all required)

1. **Per-user daily quotas** (e.g. N explore refreshes, N route calls, N detail fetches; values configurable and remote-tunable).
2. **Guest tier** with lower quotas than signed-in users.
3. **Global budget guard:** daily and monthly spend counters; when a threshold is hit, switch to degraded mode (cached feed, saved places only, "limited mode" banner) and alert you.
4. **Google Cloud budget alerts and per-API quota caps** set in the console.
5. **Server-side cache** keyed by geohash + category + time bucket, so many users in the same area share one upstream call (respect Google caching terms; verify what may be stored and for how long).
6. **Client cache** of the last good feed, saved places and the active journey.
7. **Kill switch** via remote config to disable expensive features without a release.

## P2.3 Provider strategy (reduce lock-in and cost)

| Layer | Primary (launch) | Fallback / future |
|---|---|---|
| Map rendering | Google Maps SDK | MapLibre with OSM tiles (check tile-provider usage policy) |
| Places | Google Places API (New) | OSM-based sources (Overpass or a hosted geocoder/POI API); self-host if volume grows |
| Routing | Google Routes API | OSRM / Valhalla / GraphHopper (self-host or hosted free tier) |
| Geocoding | Google | Photon / Nominatim (public instances forbid heavy use; self-host or use a hosted tier) |

Important: public demo servers (Nominatim, public Overpass, public OSRM) have strict usage policies and are **not** a production backend for a public app. Verify each provider's terms before use. The abstraction layer lets you switch without rewriting the engine.

---

# PART P3 — PRODUCTION ARCHITECTURE

```mermaid
flowchart TB
    subgraph CLIENT[Flutter Android App]
        UI[UI + Riverpod]
        AUTHC[Firebase Auth SDK + App Check]
        LOCAL[Local DB: prefs, cache, journey]
        VOICE[STT / TTS / Intent]
    end
    subgraph EDGE[Edge & Security]
        GW[API Gateway / Cloud Run ingress]
        RL[Rate limiting + quotas]
        VER[Firebase token + App Check verification]
    end
    subgraph BACKEND[FastAPI Services]
        API[/api/v1/]
        ENG[Recommendation Engine]
        DISC[Discovery + Provider Adapters]
        JRN[Journey Service]
        QUOTA[Quota & Budget Guard]
    end
    subgraph DATA[Managed Data]
        PG[(PostgreSQL)]
        REDIS[(Redis cache)]
    end
    subgraph EXT[External]
        GMP[Google Maps Platform]
        ALT[Fallback providers]
        FCM[Firebase: Auth, FCM, Crashlytics, Remote Config]
    end
    UI --> AUTHC --> FCM
    UI -->|HTTPS + ID token + App Check| GW --> RL --> VER --> API
    API --> QUOTA --> DISC --> GMP
    DISC -.fallback.-> ALT
    API --> ENG
    API --> JRN
    ENG --> REDIS
    JRN --> PG
    QUOTA --> REDIS
    UI --> LOCAL
```

## P3.1 Free-tier-friendly hosting options (verify current limits and terms before choosing)

| Component | Option | Note |
|---|---|---|
| Backend | Google Cloud Run | Scale-to-zero; generous free tier historically; verify |
| Backend (alt) | Render / Fly.io / Railway | Check sleep behaviour and free-tier status |
| PostgreSQL | Supabase / Neon | Free tiers exist; check pause/storage limits |
| Redis | Upstash | Free tier exists; check command limits |
| Auth, FCM, Crashlytics, Remote Config | Firebase | Phone OTP SMS is not free beyond limits |
| CI/CD | GitHub Actions | Free minutes for public/private repos; verify |
| Error tracking (alt) | Sentry | Free developer tier; verify |

My recommendation to start: **Firebase (Auth, Crashlytics, Remote Config, FCM) + Cloud Run + Neon/Supabase Postgres + Upstash Redis**, because it keeps everything on scale-to-zero free tiers. Antigravity must verify each current limit and report it with the source page before you commit.

## P3.2 Authentication flow

1. App start -> Firebase current user? If none -> sign-in screen with **Google Sign-In** and **Continue as guest**.
2. App Check token + Firebase ID token attached to every backend call.
3. Backend verifies both, loads or creates the user record by Firebase UID.
4. Preferences sync: local first, then upsert to server; last-write-wins with a timestamp (document conflict rules).
5. Guest -> account upgrade: link the credential and migrate local preferences and saved places.
6. Sign-out clears tokens and cached personal data on request.
7. Delete account: delete Firebase user, then backend rows (preferences, saved places, feedback, journeys), confirm to the user, and log the deletion event without personal data.

## P3.3 Extra data tables (on top of the v2 schema)

`users` (firebase_uid unique, created_at, last_seen, tier), `devices` (fcm_token, app_version), `usage_counters` (user_id, date, endpoint_group, count), `quota_overrides`, `consent_records` (user_id, policy_version, accepted_at), `audit_events` (non-PII actions), `feature_flags` (or use Remote Config). All with migrations, foreign keys with delete cascade for account deletion, and indexes on `firebase_uid` and `(user_id, date)`.

## P3.4 API additions

| Method | Endpoint | Purpose |
|---|---|---|
| POST | `/auth/session` | Verify token, create or fetch user |
| GET | `/me` | Profile, tier, remaining quota |
| DELETE | `/me` | Delete account and all data |
| GET | `/me/export` | Export my data |
| POST | `/consent` | Record policy acceptance |
| GET | `/config` | Min app version, kill switches, quota values |
| GET | `/usage` | Remaining daily quota (for UI "limited mode") |

All costly endpoints require auth, App Check, quota check and rate limit. Return a clear `429` with a retry hint and a machine-readable reason (`user_quota`, `global_budget`).

---

# PART P4 — SECURITY, PRIVACY, COMPLIANCE CHECKLISTS

## P4.1 Security

- [ ] Backend verifies Firebase ID tokens and App Check on every non-public route
- [ ] Rate limits per user and per IP; request body size limits
- [ ] Input validation with Pydantic everywhere; parameterised queries only
- [ ] Android Maps key restricted by package + SHA-1 (debug, release **and Play App Signing** SHA-1s)
- [ ] Server API keys only in the secret manager; rotated; never in the app or Git
- [ ] CORS locked down; HTTPS only; HSTS
- [ ] Dependency scanning (e.g. Dependabot) and a lockfile for Python and Dart
- [ ] No tokens or precise coordinates in logs
- [ ] Release build uses R8/obfuscation; certificate/Play Integrity checks considered
- [ ] Secrets scan in CI (e.g. gitleaks)
- [ ] Backups for PostgreSQL and a tested restore

## P4.2 Privacy and legal (not legal advice; have a qualified person review)

- [ ] Privacy policy (what data, why, retention, third parties: Google, Firebase)
- [ ] Terms of service
- [ ] In-app consent screen with versioning; re-consent when the policy changes
- [ ] Location use explained before the permission prompt; foreground-only unless justified
- [ ] Microphone use explained; no always-listening
- [ ] In-app account deletion and a web link for deletion requests (Play requirement)
- [ ] Data export
- [ ] Data retention schedule (e.g. purge impressions after N days)
- [ ] Children's data position decided (e.g. minimum age statement)
- [ ] DPDP Act (India) mapping: notice, consent, purpose limitation, withdrawal, erasure, grievance contact; verify against the current Act and Rules
- [ ] Google Maps Platform terms checked: caching limits, attribution, no storing disallowed content
- [ ] Google Play Data Safety form answers prepared from the actual data flows

## P4.3 Safety

- [ ] "Do not use while driving" notice at first run and in settings
- [ ] Voice-first, minimal-interaction driving mode
- [ ] Disclaimer that navigation guidance is advisory

---

# PART P5 — PRODUCTION PHASES FOR ANTIGRAVITY

| Phase | Scope | Exit condition |
|---|---|---|
| **P8 Auth & accounts** | Firebase Auth (Google), guest mode, token verification in FastAPI, user table, preference sync, guest upgrade, sign-out | Two accounts on two devices see their own synced preferences; guest works locally |
| **P9 Cloud backend & data** | Dockerfile, deploy to chosen host, managed Postgres + Redis, Alembic migrations in deploy, secrets, staging + prod | Staging and prod URLs live, migrations run automatically, health check green |
| **P10 Cost control & quotas** | Quota service, usage counters, per-tier limits, server-side geohash cache, global budget guard, degraded mode UI, kill switch, cost script with 3 scenarios | Exceeding quota gives a friendly limited mode; load test shows cache hit rate and capped upstream calls |
| **P11 Security & abuse** | App Check/Play Integrity, rate limiting, key restrictions, dependency and secret scanning, pen-test checklist | Unauthenticated or tampered requests to costly endpoints are rejected (tests prove it) |
| **P12 Observability & CI/CD** | Crashlytics/Sentry, structured logs, metrics (API calls, cache hits, p95 latency, error rate), alerts, GitHub Actions (lint, test, build, deploy), release signing, remote config | Push to main runs CI; staged deploy works; a forced crash appears in the dashboard |
| **P13 Compliance & store listing** | Privacy policy and terms, consent flow, delete-account and export, Data Safety answers, store listing assets, screenshots, content rating | All Part P4 checklists ticked or flagged for review |
| **P14 Beta & launch** | Internal testing -> closed testing -> production with staged rollout; fix crash and ANR issues | Play requirements met (verify current testing rules for new developer accounts); crash-free sessions at your target |
| **P15 Post-launch ops** | Monitor cost and errors, review feedback, tune weights/quotas, dependency updates, incident runbook | Weekly ops checklist running |

## P5.1 Production quality gates

- Crash-free sessions and ANR rate within Play vitals thresholds
- Cold start and map-ready time budgets on a low-end device
- Battery test for a 30-minute active journey
- Backend p95 latency target and error budget defined
- Load test at your expected peak (e.g. 10x expected concurrent users) with upstream call counts measured
- Accessibility pass (TalkBack, large text, contrast)
- Localisation: English + Hindi minimum; externalised strings
- Offline: last good feed, saved places and active journey usable

---

# PART P6 — PLAY STORE LAUNCH CHECKLIST

- [ ] Google Play developer account (one-time registration fee; verify current amount and identity verification steps)
- [ ] Check current closed-testing requirements for new personal accounts (tester count and duration have changed before; verify)
- [ ] App signing by Play App Signing; register release SHA-1 in Firebase and Google Cloud key restrictions
- [ ] App bundle (.aab), version code strategy, release notes
- [ ] Store listing: title, short and full description, icon, feature graphic, screenshots
- [ ] Content rating questionnaire
- [ ] Data Safety form and location-permission declaration with a clear use justification
- [ ] Privacy policy URL and account-deletion URL
- [ ] Target the current required Android API level (verify the latest Play requirement)
- [ ] Pre-launch report reviewed; staged rollout starting small

---

# PART P7 — NEW FEATURES SPECIFIC TO A PUBLIC APP

| # | Feature | Pri |
|---|---|---|
| 1 | Guest mode with upgrade-to-account | A |
| 2 | Cross-device preference and saved-place sync | A |
| 3 | "Limited mode" banner explaining quota or offline state | A |
| 4 | In-app feedback and bug report (with optional log attach, no PII) | A |
| 5 | Remote-config kill switches and quota tuning | A |
| 6 | Onboarding consent + "what we store" page | A |
| 7 | Referral/share-app link | C |
| 8 | Optional donation or "support the app" link to offset API cost | C |
| 9 | Opt-in anonymous usage analytics with a clear toggle | B |
| 10 | In-app announcements/changelog | C |

---

# PART P8 — RISKS TO REVIEW BEFORE YOU COMMIT

1. **API cost at scale** is the biggest risk for a free app. Without a revenue plan (ads, optional subscription, donations, sponsorship) growth can exceed your budget. Decide the monetisation or cost-cap policy early, even if you launch free.
2. **Google terms:** caching and storing Places data is restricted. Store `place_id` and only what the terms allow; refresh other fields.
3. **Solo-maintainer load:** production means on-call responsibility. Keep scope small: Explore mode, destination mode, stops, voice, sync.
4. **Voice and STT:** on-device vs network STT affects privacy text and cost; document it.
5. **Policy churn:** free-tier sizes and Play rules change. Re-verify before launch, not only at design time.

---

# PART P9 — FINAL PRODUCTION CHECKLIST

- [ ] MVP acceptance tests AC-01 to AC-20 still pass after auth and quotas are added
- [ ] Google Sign-In and guest mode work; token verified server-side
- [ ] Preferences sync across two devices
- [ ] Quota exhaustion shows limited mode, not an error screen
- [ ] Global budget guard tested with a simulated spike
- [ ] Delete-account removes all server data (verified by test)
- [ ] App Check/Play Integrity enforced; tampered client rejected
- [ ] CI/CD, staging and prod environments, signed release build
- [ ] Monitoring and budget alerts live and tested
- [ ] Privacy policy, terms, consent, Data Safety form done
- [ ] Beta testing completed; crash-free target met
- [ ] Cost model with 3 scenarios documented; budget cap set
- [ ] Runbook: outage, key leak, cost spike, data-deletion request


---

# VOLUME III — APPENDIX: DETAILED REFERENCE FROM THE ORIGINAL BLUEPRINT (Parts A1-A9)

> These are the detailed flows, contracts, schemas and scenarios from the original project blueprint. They are illustrative contracts: real coordinates, places and values must always come from actual device/API data.

## A1. Project constraints preserved from the original

| Area | Decision |
|---|---|
| Alerts | Android text-to-speech plus notification support |
| Database | SQLite for the small initial deployment; PostgreSQL for the production-style backend |
| Scope | Render RouteWise's own map and navigation with Google Maps Platform. Never modify, inject into or control the official Google Maps app |
| Process | Build in manageable phases. Never generate the whole system as one untested code dump |
| Future | iOS later; Android is the priority |

## A2. Detailed flow diagrams

### A2.1 Launch and Explore mode

```mermaid
flowchart TD
    A([Open RouteWise]) --> B{First launch?}
    B -->|Yes| C[Show onboarding]
    B -->|No| D[Load saved preferences]
    C --> E[Collect user preferences]
    E --> F[Save preferences]
    F --> G[Check location permission]
    D --> G
    G --> H{Permission granted?}
    H -->|No| I[Explain why location is needed]
    I --> J[Allow retry or open settings]
    J --> G
    H -->|Yes| K{Location services enabled?}
    K -->|No| L[Show location unavailable state]
    L --> M[Ask user to enable location]
    M --> K
    K -->|Yes| N[Obtain current location]
    N --> O{Valid location available?}
    O -->|No| P[Show loading/retry state]
    P --> N
    O -->|Yes| Q[Load saved journey state]
    Q --> R{Active destination exists?}
    R -->|Yes| S[Restore destination mode]
    R -->|No| T[Activate Explore mode]
    T --> U[Search nearby places]
    U --> V[Filter and deduplicate]
    V --> W[Rank using preferences and context]
    W --> X[Show map markers and recommendation cards]
    X --> Y[Monitor meaningful location changes]
    Y --> Z{Refresh threshold reached?}
    Z -->|No| Y
    Z -->|Yes| U
```

### A2.2 Explore recommendation pipeline

```mermaid
flowchart TD
    A[Current location] --> B[Load user preferences]
    B --> C[Determine search radius]
    C --> D[Select relevant categories]
    D --> E[Nearby Places search]
    E --> F[Normalize place data]
    F --> G[Deduplicate place results]
    G --> H[Apply distance and quality filters]
    H --> I[Check available opening information]
    I --> J[Build contextual features]
    J --> K[Calculate recommendation score]
    K --> L[Apply diversity and repetition controls]
    L --> M[Sort recommendations]
    M --> N[Return ranked results]
    N --> O[Display map markers and cards]
    O --> P[User action]
    P --> Q{Action?}
    Q -->|Details| R[Open place details]
    Q -->|Navigate| S[Start direct navigation to place]
    Q -->|Save| T[Save place]
    Q -->|Dismiss| U[Suppress place for a period]
```

### A2.3 Destination-based recommendation flow

```mermaid
flowchart TD
    A[User enters destination] --> B[Get current location]
    B --> C[Request route from Routes API]
    C --> D[Display route and destination]
    D --> E[Extract route geometry]
    E --> F[Create route search corridor]
    F --> G[Select relevant categories]
    G --> H[Search places near route]
    H --> I[Deduplicate candidates]
    I --> J[Calculate route detour]
    J --> K[Preference and context scoring]
    K --> L[Filter unsuitable candidates]
    L --> M[Rank recommendations]
    M --> N[Display recommendations]
    N --> O[Monitor route and location]
    O --> P{Meaningful route/location change?}
    P -->|No| O
    P -->|Yes| F
```

### A2.4 Intermediate-stop flow

```mermaid
flowchart TD
    A[User is navigating to original destination A] --> B[RouteWise shows recommendation B]
    B --> C[User selects Add as stop]
    C --> D[Preserve original destination A]
    D --> E[Insert B into ordered waypoints]
    E --> F[Request updated route: current location -> B -> A]
    F --> G{Route successful?}
    G -->|No| H[Show error and preserve previous route]
    H --> A
    G -->|Yes| I[Update route on map]
    I --> J[Navigate to B]
    J --> K{Arrived at B?}
    K -->|No| J
    K -->|Yes| L[Mark B completed]
    L --> M[Recalculate/continue route to A]
    M --> N[Navigate to original destination A]
    N --> O[Journey completed]
```

### A2.5 Voice-alert flow

```mermaid
flowchart TD
    A[Receive location update] --> B[Load eligible recommendations]
    B --> C[Calculate distance and route relationship]
    C --> D{Alert conditions satisfied?}
    D -->|No| A
    D -->|Yes| E{Already alerted recently?}
    E -->|Yes| A
    E -->|No| F{Voice alerts enabled?}
    F -->|No| A
    F -->|Yes| G[Select highest-priority alert]
    G --> H[Speak concise message]
    H --> I[Record alert timestamp and place ID]
    I --> A
```

### A2.6 Voice interaction pipeline

```mermaid
flowchart TD
    A[User taps microphone] --> B[Check microphone permission]
    B --> C{Permission granted?}
    C -->|No| D[Explain permission and offer settings]
    C -->|Yes| E[Capture speech]
    E --> F[Speech-to-text]
    F --> G[Normalize transcript]
    G --> H[Intent and entity recognition]
    H --> I[Resolve context]
    I --> J{Intent recognized confidently?}
    J -->|No| K[Ask a short clarification]
    J -->|Yes| L[Validate requested action]
    L --> M{Consequential action?}
    M -->|Yes| N[Ask for confirmation when appropriate]
    M -->|No| O[Execute command]
    N --> P{Confirmed?}
    P -->|No| Q[Cancel action]
    P -->|Yes| O
    O --> R[Fetch recommendations or update app state]
    R --> S[Generate concise response]
    S --> T[Text-to-speech]
    T --> U[Show transcript and response in UI]
    U --> V[Continue conversation or return to listening state]
```

## A3. Data contracts (illustrative only)

### A3.1 Recommendation-engine input context

The engine receives a structured context object, never UI state.

```json
{
  "mode": "explore",
  "current_location": { "latitude": 0.0, "longitude": 0.0, "accuracy_meters": 20 },
  "destination": null,
  "preferences": {
    "categories": ["cafe", "tourist_attraction", "fuel_station"],
    "max_distance_km": 5,
    "price_preference": "moderate"
  },
  "context": { "local_time": "14:30", "day_of_week": "Saturday", "activity_mode": "unknown" },
  "previously_shown_place_ids": []
}
```

Destination mode additionally includes: original destination, current route geometry, active target, existing waypoints, and maximum acceptable detour.

### A3.2 Journey model

```json
{
  "journey_id": "local-or-server-id",
  "mode": "destination",
  "original_destination": { "place_id": "destination-place-id", "name": "Destination A" },
  "active_target": { "place_id": "stop-place-id", "name": "Place B" },
  "stops": [
    { "place_id": "stop-place-id", "name": "Place B", "status": "pending", "sequence": 1 }
  ],
  "completed_stop_ids": [],
  "skipped_stop_ids": []
}
```

Use typed Dart models and backend schemas. The JSON is conceptual.

### A3.3 Explore request

```json
{
  "latitude": 0.0,
  "longitude": 0.0,
  "radius_meters": 5000,
  "categories": ["cafe", "tourist_attraction"],
  "local_time": "14:30",
  "previously_shown_place_ids": []
}
```

### A3.4 Route request

```json
{
  "current_location": { "latitude": 0.0, "longitude": 0.0 },
  "destination": { "place_id": "destination-place-id" },
  "route_polyline": "encoded-polyline",
  "categories": ["restaurant", "fuel_station"],
  "max_detour_minutes": 10
}
```

### A3.5 Recommendation response

```json
{
  "mode": "explore",
  "generated_at": "ISO-8601 timestamp",
  "recommendations": [
    {
      "place_id": "provider-place-id",
      "name": "Example Place",
      "category": "cafe",
      "distance_meters": 800,
      "rating": null,
      "open_status": "unknown",
      "score": 0.82,
      "reasons": ["Matches your cafe preference", "Near your current location"]
    }
  ]
}
```

Validate responses and omit unavailable fields. Never fill them with made-up values.

## A4. Database column reference

| Table | Columns |
|---|---|
| `users` | id, display_name (optional), created_at, updated_at (+ `firebase_uid`, `tier`, `last_seen` from Part P3) |
| `user_preferences` | id, user_id, categories (relation or JSON), preferred_radius_meters, price_preference, voice_alerts_enabled, alert_frequency, updated_at |
| `places_cache` | place_id, name, category, latitude, longitude, rating (nullable), opening_data (nullable), raw_provider_data (only where terms permit), fetched_at, expires_at |
| `journeys` | id, user_id, mode, original_destination_place_id, active_target_place_id, status, created_at, updated_at |
| `journey_stops` | id, journey_id, place_id, sequence, status, added_at, completed_at |
| `recommendation_feedback` | id, user_id, place_id, action (saved, dismissed, selected, irrelevant), created_at |
| `recommendation_impressions` | id, session_id, place_id, shown_at, alert_sent_at (nullable) |

Use foreign keys, indexes and migrations. Respect provider caching terms: do not store provider data indefinitely unless the terms allow it. Add spatial indexes if PostGIS is adopted. In the pre-login MVP, local persistence is enough for preferences and journey recovery; accounts arrive in Phase P8.

## A5. Screen structure

**Main map screen (central experience):** full map; current-location indicator; search/destination input; Explore-mode indicator when no destination exists; recommendation markers; bottom recommendation panel; recenter button; navigation controls when a journey is active; voice-alert mute control; microphone button with listening indicator, live transcript, short response and stop-speaking control; settings/profile access. Recommendations must be visible right after location is obtained, even with an empty destination field.

**Onboarding and preferences:** introduction, category selection, radius, optional preference fields, voice-alert preference, continue.

**Place details panel:** place information, recommendation reason, Navigate / Add as stop, Save / Dismiss.

**Journey panel:** original destination, active target, ordered stops with status, remove/skip/reorder controls, end-journey action.

**Settings:** preferences, radius, voice alert controls, location permission guidance, saved places, about/privacy.

## A6. Refresh strategy (tunable starting points)

- Refresh Explore candidates after a meaningful movement threshold (a few hundred metres) or a cooldown.
- Refresh route recommendations when the route changes or the user has progressed enough.
- Reuse valid cached candidates between refreshes; offer a manual refresh.
- Keep current cards visible until new results are ready, so the UI does not flicker.
- Tune thresholds with real-device battery and API-cost measurements.

## A7. Voice interaction reference

**Goals.** The user can: ask for nearby recommendations with no destination; ask by category; repeat the list or one item; go to next/previous; ask for more; ask why a place was recommended; ask distance, rating or opening info when available; start navigation; add a stop during a journey; mute or enable alerts; stop speech; clear or replace a destination with confirmation.

**Example phrases:** "What do you recommend nearby?" · "Find cafes near me." · "Show me tourist places." · "Repeat the recommendations." · "Tell me the second recommendation again." · "What is the next place?" · "Why are you recommending this restaurant?" · "Navigate to the first one." · "Add that cafe as a stop." · "What are the fuel stations ahead?" · "Stop speaking." · "Turn off voice alerts." The command set must be extensible, never exact-phrase-only.

**Sample conversation**

- User: "What do you recommend nearby?"
- RouteWise: "I found three places matching your preferences: a cafe nearby, a tourist attraction, and a fuel station. Would you like details?"
- User: "Repeat the first one."
- RouteWise: "The first recommendation is [name], about [distance] away. [Rating/opening info if available]. I recommended it because [actual reason]."
- User: "Navigate there."
- RouteWise: with no destination, starts a direct journey; during an active journey, asks whether to add it as a stop or replace the destination. It never silently discards the original destination.
- User: "What else is nearby?"
- RouteWise: shows the next ranked results, respecting repetition controls.

All spoken facts come from current app/provider data. If a value is unavailable, say it is unavailable.

**Speech pipeline rules:** capture audio only after an explicit mic action or a clearly disclosed listening mode; show the transcript; resolve intent and entities; execute; speak a concise response and also show it as text; allow interruption; handle errors, silence, unsupported language and network failure. Do not assume speech recognition is offline. Document how audio and transcripts are processed. Never record or upload audio continuously without a clear, consent-based feature.

**Voice safety:** the user must not need the screen to understand a spoken answer; keep replies short while navigating; avoid long lists while moving; never start an ambiguous destination or waypoint action; confirm replace/clear and other material journey changes; adding a stop preserves the original destination; offer a clear cancel/stop-speech command; never claim success before the action succeeds; no always-listening wake word in the MVP unless explicitly approved with privacy handling.

**Voice tests:** mic permission granted/denied · successful transcription · empty or unintelligible speech · category filter by voice · repeat the list · repeat one item · next/previous resolution · "why this place" · start navigation by voice · add a stop by voice while preserving the destination · ambiguous commands trigger clarification · stop TTS · mute/enable alerts · recognition or network failure · no action after low-confidence transcription.

**Voice acceptance criterion:** a user can ask for nearby recommendations, hear them, ask for them again, ask about one result and start a supported navigation action without manually searching through the cards.

## A8. Interaction model: proactive AND user-directed

| Situation | Required behaviour |
|---|---|
| App opens, no destination, no request | Automatically show personalised nearby recommendations |
| App opens, active destination, no request | Automatically show route-aware recommendations |
| User asks for a category | Refine to that category and show matches |
| User asks for an attribute | Apply it only with reliable data; explain when it cannot be verified |
| User asks for more | Show additional ranked results without needless repeats |
| User asks to repeat or explain | Use the current recommendation context |
| User ends a focused request | Allow return to the general proactive feed |
| User moves to a new area | Refresh at the configured threshold |
| No saved preferences | Use sensible defaults and keep recommending |
| Location unavailable | Show a recovery state; never fabricate location-aware results |

Voice and touch parity: every voice action calls the same service as its touch equivalent. Users can speak naturally about displayed items ("repeat those", "what about cafes?", "tell me about the first one", "show something closer", "navigate there"). Keep the current list and selected item in short-lived context; never guess on ambiguity. Show the transcript and the response; let the user stop TTS instantly.

**Extra acceptance scenarios from the original blueprint (add to AC-01..AC-20):**

| ID | Scenario | Expected |
|---|---|---|
| AC-21 | User changes preferences | Ranking reflects the update |
| AC-22 | Same recommendation appears repeatedly | Duplicate/repetition controls reduce repeats |
| AC-23 | Proactive feed while the route or location changes | Feed keeps updating appropriately |
| AC-24 | App never needs the user to ask first | Recommending starts without any request |

## A9. Demonstration scripts

**Demo A, no destination:** open RouteWise → complete onboarding and choose preferences → enter no destination → show current location → show nearby recommendations → move or simulate a location update → show the refresh → select a place and start direct navigation.

**Demo B, destination and intermediate stop:** enter a destination → show the route → show route recommendations → add a recommended place as an intermediate stop → show the updated route through the stop → complete the stop → show continuation to the original destination.

**Demo C, voice:** enable voice alerts → move near an eligible recommendation in a controlled test → one concise spoken alert → duplicate suppression → disable voice alerts and confirm no speech. Then voice requests: ask for nearby places, repeat, ask about one, navigate there.

**Demo D, production readiness (new):** sign in with Google on two devices and show synced preferences → use guest mode → trigger quota exhaustion and show "limited mode" → delete the account and show data removal.

**Core distinction to remember:**

| User situation | RouteWise behaviour |
|---|---|
| Opens the app without a destination | Automatically show nearby personalised recommendations (Explore mode) |
| Enters a destination | Show route-aware recommendations |
| Selects a recommendation during an active journey | Add it as an intermediate stop and preserve the original destination |

The first milestone is not a complex AI model or many features. It is a reliable app that gets the user's location, shows useful personalised recommendations without a destination, and then transitions correctly into destination-based navigation. Build the foundation correctly first; add complexity only after each stage works and is tested.
