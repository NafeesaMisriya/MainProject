# RouteWise — Complete Architecture, Implementation Journey, APIs/Keys & Bug-Fix Reference

**Repository:** `C:\Users\Admin\Desktop\MainPro\MainProject`  
**Current Production Commit (`main`):** `560413d`  
**Live Production Backend:** https://routewise-backend-ct7w.onrender.com  
**Operating Cost:** **\$0 / month** (100% card-free free-tier cloud services + on-device Android speech)

---

## 1. System Architecture & Execution Flow Diagrams

### 1.1 High-Level System Architecture

```mermaid
flowchart TD
    subgraph Mobile["Flutter Android Client (com.routewise.routewise)"]
        UI["Map-First UI & Dedicated Driving Mode\n(HomeMapScreen, DrivingRecommendationStrip)"]
        MapSDK["MapLibre GL + OpenFreeMap Vector Tiles\n(Liberty, Bright, Light Styles)"]
        State["Riverpod StateNotifiers\n(Explore, Destination, Journey, Voice, Auth, Location)"]
        LocalVoice["Deterministic Fast-Path Parser\n(VoiceIntentParser < 5 ms)"]
        LocalStore["SharedPreferences\n(Client UUID, Prefs, Last-Good Offline Feed)"]
        KotlinBridge["Android Native Kotlin Bridges (MainActivity.kt)\nroutewise/voice | routewise/auth | routewise/navigation_handoff"]
        AndroidOS["Android OS Native Services\nSpeechRecognizer (STT) | TextToSpeech (TTS) | Fused GPS"]
    end

    subgraph Backend["FastAPI Production Backend (Render Free Web Service)"]
        API["REST API v1 (/api/v1/*)\nhealth, recommendations, routes, geocoding, journeys, voice, account"]
        AuthGuard["Principal & Security Layer\nFirebaseRs256TokenVerifier + X-RouteWise-Client-Id"]
        BudgetCache["Quota & Caching Layer\nRequestBudgetGuard + Geohash TTLCache (1800s)"]
        RecEngine["Unified Recommendation Engine\n7-Factor Scoring + Chainage Filter + Preference Gates"]
        ProviderReg["ProviderRegistry & Fallback Orchestrator"]
        VoiceSvc["GeminiVoiceAgentService\nStructured JSON Schema + Zero-Fabrication Guard"]
    end

    subgraph Data["Persistent Cloud Storage"]
        NeonDB["Neon Serverless PostgreSQL\n9 Tables (Alembic 0001_initial_schema, PgBouncer SSL)"]
        SQLiteDev["Local SQLite (aiosqlite)\nDevelopment & Automated Tests Only"]
    end

    subgraph External["Zero-Cost External Providers (Server-Side Proxied)"]
        OpenFreeMap["OpenFreeMap Tile CDN\n(No Key, Direct Vector Tiles)"]
        HeiGIT["OpenRouteService by HeiGIT\n(Primary Driving Directions & Alternatives)"]
        Geoapify["Geoapify APIs\n(Places v2, Place Details, Geocoding, Fallback Routing)"]
        Gemini["Google AI Studio Gemini API\n(gemini-2.5-flash Conversational Brain)"]
        Firebase["Firebase Spark Authentication\n(Google Sign-In Public X.509/JWKS Certs)"]
    end

    UI --> MapSDK
    MapSDK -->|"HTTPS Vector Tiles"| OpenFreeMap
    UI --> State
    State --> LocalVoice
    State --> LocalStore
    State -->|"MethodChannel"| KotlinBridge
    KotlinBridge --> AndroidOS

    State -->|"HTTPS JSON + Bearer Token + X-RouteWise-Client-Id"| API
    API --> AuthGuard
    AuthGuard -->|"Verify RS256 Public Certs"| Firebase
    API --> BudgetCache
    API --> RecEngine
    API --> VoiceSvc
    RecEngine --> ProviderReg

    API -->|"SQLAlchemy 2.x Async (psycopg v3)"| NeonDB
    API -.->|"APP_ENV=development"| SQLiteDev

    ProviderReg -->|"ORS_API_KEY"| HeiGIT
    ProviderReg -->|"GEOAPIFY_API_KEY"| Geoapify
    VoiceSvc -->|"GEMINI_API_KEY (x-goog-api-key)"| Gemini
```

---

### 1.2 End-to-End Route & Unified Context-Aware Recommendation Flow

Every recommendation combines **three live inputs simultaneously**: (1) current GPS coordinates, (2) saved user preferences (categories, radius, dietary, budget), and (3) active or previewed selected-route geometry.

```mermaid
flowchart LR
    GPS["1. Live Foreground GPS\n(Geolocator Stream)"] --> Ctx["Unified Request Context"]
    Prefs["2. Saved User Preferences\n(Interests, Radius, Dietary, Budget)"] --> Ctx
    Route["3. Selected Route Geometry\n(Explore: none | Preview/Nav: active polyline)"] --> Ctx

    Ctx --> Seq["Sequenced Mobile Dispatch\n1. POST /routes/alternatives\n2. Reuse geometry in POST /recommendations/route"]
    Seq --> Quota["Backend Principal & Budget Check\n(Guest UUID or Firebase UID)"]

    Quota --> Slice["Continuous Route Chainage Projection\nproject_point_onto_polyline()\nSlice remaining route ahead of live GPS"]
    Slice --> Sample["Corridor Sampling\nOrigin: full preferred_radius_m (limit 30)\nLookahead points: min(radius, 2000m) lateral corridor"]
    Sample --> Fetch["Geoapify Places v2 Query\n(Geohash TTLCache -> Live API)"]

    Fetch --> Gates["Strict Eligibility Filters\n1. Straight-line GPS <= preferred_radius_m\n2. Chainage ahead of user (-80m GPS tolerance)\n3. Saved category filter (or DEFAULT_CATEGORIES)\n4. Dietary & Budget hard eligibility gates"]
    Gates --> Detour["Top-K Detour Calculation & Distance Split\ndistance_from_current_gps_m\ndistance_along_route_m\ndetour_distance_m & detour_minutes"]
    Detour --> Score["Explainable 7-Factor Weighted Ranking\n+ Bayesian Rating Shrinkage + Dismissed Penalty"]
    Score --> Output["Mobile UI & Proactive Voice\nExplore Cards / Driving Strip (1-3 pills)\n+ Hands-Free TTS Announcement"]
```

---

### 1.3 Hybrid Hands-Free Voice & Gemini Conversational Flow

RouteWise uses an on-device **urgent command fast-path** (< 5 ms, works completely offline) combined with a **server-side Gemini 2.5 Flash conversational planner** that never exposes API keys to the client and safely falls back to local deterministic parsing if offline or rate-limited.

```mermaid
sequenceDiagram
    participant User as Driver / User
    participant Native as MainActivity.kt (STT & TTS)
    participant Voice as VoiceNotifier (Flutter)
    participant Fast as VoiceIntentParser (Local)
    participant API as FastAPI (/api/v1/voice/converse)
    participant Gemini as Gemini 2.5 Flash (thinkingBudget: 0)
    participant App as Shared App Notifiers (Explore/Dest/Journey)

    Note over Native,Voice: Default foreground hands-free session starts once Location + Mic granted
    User->>Native: Speaks natural command or follow-up question
    Native->>Voice: onSpeechResult(transcript, confidence)
    Note over Native: Placeholder 0.0f OEM confidence ignored; real confidence < 0.50 rejected (AC-18)

    Voice->>Fast: Check urgent local fast-path (mute, stop, pause, cancel, clear, reroute)
    alt Urgent Fast-Path Match (< 5 ms, Offline-Capable)
        Fast-->>Voice: Matched VoiceIntent
        Voice->>App: Execute action immediately
    else Conversational / Natural-Language Utterance
        Voice->>API: POST /api/v1/voice/converse (transcript + grounded top-5 places + route snapshot)
        API->>Gemini: generateContent (x-goog-api-key, responseSchema, zero-fabrication system prompt)
        alt Gemini Succeeds Within Quota & Timeout
            Gemini-->>API: Strict JSON {action, spoken_reply, category, query, place_index, detail_aspect}
            API-->>Voice: VoiceConverseResponse (provider_used="gemini", fallback_used=false)
        else Offline / Quota Reached / Timeout
            API-->>Voice: Fallback flag or network error
            Voice->>Fast: Local deterministic VoiceIntentParser fallback
        end
        Voice->>App: Execute grounded action via shared _executeIntent()
    end

    App-->>Voice: Updated state & factual place/route metadata
    Voice->>Native: Cancel _autoResumeTimer -> tts.speak(USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
    Native-->>Voice: onTtsDone callback
    Voice->>Native: Auto-resume hands-free listening after 450 ms echo guard
```

---

### 1.4 Application Mode & Destination Invariant State Machine

```mermaid
stateDiagram-v2
    [*] --> ExploreMode: App Launch + GPS Fix

    state ExploreMode {
        [*] --> NearbyDiscovery: Current GPS + Saved Interests + Preferred Radius
        NearbyDiscovery --> TempCategoryFilter: Voice/Chip Category Focus
        TempCategoryFilter --> NearbyDiscovery: "Show all recommendations" (clearFocus)
    }

    ExploreMode --> RoutePreviewMode: Select Searched Destination or Recommendation

    state RoutePreviewMode {
        [*] --> PreviewAlternatives: Fetch Fastest / Shortest / Easiest Polylines
        PreviewAlternatives --> TapAlternative: Tap Map Polyline or Mode Chip
        TapAlternative --> RefreshCorridorRecs: Refresh Along-Route Recommendations
        RefreshCorridorRecs --> PlannedStopovers: Add / Remove / Reorder Preview Stops (DestinationState.plannedStops)
        PlannedStopovers --> PreviewAlternatives: Recalculate Preview Route (Does NOT auto-start navigation)
    }

    RoutePreviewMode --> ExploreMode: Confirm Clear Destination Dialog
    RoutePreviewMode --> DedicatedDrivingMode: User Explicitly Taps "Start Navigation"

    state DedicatedDrivingMode {
        [*] --> ActiveLegGuidance: Preserves Exact Selected Preview RoutePlan
        ActiveLegGuidance --> StopoverInsertion: Add Intermediate Stop (originalDestination immutable!)
        StopoverInsertion --> ActiveLegGuidance: activeTarget = next pending stop
        ActiveLegGuidance --> StopArrival: GPS Within Arrival Threshold of Intermediate Stop
        StopArrival --> ActiveLegGuidance: Auto-Advance activeTarget -> Next Stop or originalDestination
        ActiveLegGuidance --> OffRouteReroute: Route Deviation Detected (Preserves last valid route on failure)
    }

    DedicatedDrivingMode --> ExploreMode: Arrival at originalDestination or Exit Navigation
```

---

## 2. Tools, Technology Stack, External APIs & Keys Reference

> **Security Policy:** No secret values, raw API keys, passwords, or private tokens are stored in source control or printed in this document. All secrets reside strictly in untracked local environment files (`backend/.env`, `mobile/android/key.properties`, `mobile/android/app/google-services.json`) or encrypted Render Environment Variables.

### 2.1 Frontend & Mobile Toolchain

| Layer | Tool / Package | Version | Purpose in RouteWise |
| :--- | :--- | :--- | :--- |
| **Framework** | Flutter / Dart | Flutter `3.50.2` / Dart `3.14.2` | Cross-platform UI, map overlays, reactive state, release APK compilation |
| **State Management** | `flutter_riverpod` | `2.6.1` | `StateNotifier` providers for location, explore, destination, journey, voice, preferences, and auth |
| **HTTP Client** | `dio` | `5.11.1` | `apiDioProvider` injecting `Authorization: Bearer <idToken>` and `X-RouteWise-Client-Id` |
| **In-App Vector Map** | `maplibre_gl` | `0.28.1` | Hardware-accelerated vector map rendering, GeoJSON route polylines, `onLineTapped` route selection |
| **Live GPS** | `geolocator` | `14.2.0` | Foreground location permissions, continuous position/speed/heading stream |
| **Local Persistence** | `shared_preferences` | `2.5.6` | Device UUID (`X-RouteWise-Client-Id`), user preferences, onboarding completion, last-good offline feed |
| **Native Android Speech** | Kotlin `SpeechRecognizer` + `TextToSpeech` | Android SDK `36` | Zero-cost on-device STT & navigation-grade TTS over `routewise/voice` `MethodChannel` |
| **Native Auth & Handoff** | Kotlin `FirebaseAuthHelper` + Intent Bridge | Android SDK `36` / JBR OpenJDK `25` | Native Google Sign-In (`routewise/auth`) and optional external Google Maps handoff (`routewise/navigation_handoff`) |

### 2.2 Backend, Database & Infrastructure Toolchain

| Layer | Tool / Package | Version | Purpose in RouteWise |
| :--- | :--- | :--- | :--- |
| **Runtime & Web API** | Python + `fastapi` + `uvicorn[standard]` | Python `3.13.2` / FastAPI `0.165.2` | Async REST API, Pydantic v2 schema validation, dependency injection |
| **Settings & Secrets** | `pydantic-settings` | `2.16.4` | Typed `Settings` with `SecretStr` masking and production PostgreSQL enforcement |
| **Async ORM** | `sqlalchemy[asyncio]` + `greenlet` | `2.1.10` | Unified async ORM across local SQLite and production Neon PostgreSQL |
| **Database Drivers** | `psycopg[binary]` (prod) / `aiosqlite` (dev) | `3.3.10` / `0.22.1` | Async PostgreSQL driver compatible with Neon PgBouncer (`-pooler`) and local SQLite driver |
| **Schema Migrations** | `alembic` | `1.20.1` | Versioned DDL schema management (`0001_initial_schema` across 9 tables) |
| **Upstream HTTP** | `httpx` | `0.29.0` | Async non-blocking calls to HeiGIT ORS, Geoapify, Google JWKS certs, and Gemini |
| **JWT Cryptography** | `PyJWT` + `cryptography` | `2.15.1` / `51.0.1` | Genuine RS256 signature verification of Firebase ID tokens against Google X.509 certificates |
| **Quality & Testing** | `ruff` + `pytest` + `pytest-asyncio` | `0.17.6` / `9.2.0` | Linting, formatting, and 84 automated unit/integration/security regression tests |
| **Cloud Hosting & DB** | Render Free Web Service + Neon Free Postgres | Free Tiers (\$0) | Public HTTPS FastAPI hosting (`render.yaml`) + persistent serverless PostgreSQL |

---

### 2.3 External APIs, Endpoints, Free-Tier Quotas & Keys Matrix

| Capability | Provider & Base Endpoint | Key / Credential Variable Name | Where Configured | Free-Tier Limit & RouteWise Budget Guard |
| :--- | :--- | :--- | :--- | :--- |
| **Vector Map Tiles** | **OpenFreeMap**<br>`https://tiles.openfreemap.org/styles/{liberty\|bright\|positron}` | *None required* (keyless public vector tiles) | `mobile/lib/core/map/map_styles.dart` | Unlimited fair-use (\$0, no card). Complies with OpenStreetMap ODbL via persistent `AttributionBadge`. |
| **Primary Driving Routes & Alternatives** | **OpenRouteService (HeiGIT)**<br>`https://api.heigit.org/openrouteservice/v2/directions/driving-car/geojson` | `ORS_API_KEY` | `backend/.env` (local)<br>Render Env Vars (prod) | ~2,000 req/day, 40 req/min free without card.<br>Guarded at `ORS_DAILY_LIMIT=1600`, `ORS_PER_MINUTE_LIMIT=30`. Auto-falls back to Geoapify Routing. |
| **Places Discovery, Details, Geocoding & Fallback Routing** | **Geoapify**<br>`/v2/places`, `/v2/place-details`, `/v1/geocode/search`, `/v1/routing` | `GEOAPIFY_API_KEY` | `backend/.env` (local)<br>Render Env Vars (prod) | 3,000 credits/day free without card.<br>Guarded at `GEOAPIFY_DAILY_LIMIT=2400` + 30-min geohash `TTLCache`. |
| **Dev-Only OSM Fallback** | **Overpass API** | `ENABLE_OVERPASS_DEV_FALLBACK` (`false` in prod) | `backend/app/core/config.py` | Strictly blocked whenever `APP_ENV != development` (`overpass_allowed == False`). |
| **Conversational Voice Brain** | **Google AI Studio (Gemini API)**<br>`https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent` | `GEMINI_API_KEY`<br>`GEMINI_MODEL=gemini-2.5-flash` | `backend/.env` (local)<br>Render Env Vars (prod) | Free tier (\$0, no billing account). Sent via `x-goog-api-key` header.<br>Guarded at `GEMINI_DAILY_LIMIT=400`, `GEMINI_PER_MINUTE_LIMIT=10`. Falls back to local `VoiceIntentParser`. |
| **User Authentication** | **Firebase Authentication (Spark Plan)**<br>Google X.509 certs (`securetoken@system.gserviceaccount.com`) | `FIREBASE_PROJECT_ID` (backend)<br>`google-services.json` + Signing `SHA-1` (mobile) | Render Env Vars + `mobile/android/app/google-services.json` + Firebase Console | Free Spark tier (Google Sign-In only; paid Phone/SMS OTP disabled). Guest Mode works with zero sign-in via `X-RouteWise-Client-Id`. |
| **Production Database** | **Neon Serverless PostgreSQL** | `DATABASE_URL` (pooled `-pooler` SSL)<br>`NEON_DIRECT_URL` (local Alembic CLI only) | Render Env Vars (`DATABASE_URL`)<br>Local shell (`NEON_DIRECT_URL`) | 0.5 GB storage, free tier (\$0, no card). Enforced in production via `_enforce_postgres_in_production` validator. |
| **Mobile Compile-Time Target** | **RouteWise FastAPI Backend** | `--dart-define=APP_ENV=production`<br>`--dart-define=API_BASE_URL=https://routewise-backend-ct7w.onrender.com` | Flutter build CLI args (`AppConfig`) | Release builds throw `StateError` on startup if `API_BASE_URL` is missing, non-HTTPS, or points to `localhost`/`10.0.2.2`. |
| **Android Release Signing** | **Upload / Release Keystore** | `storeFile`, `storePassword`, `keyAlias`, `keyPassword` | `mobile/android/key.properties` + `.jks` file (gitignored) | Signs `RouteWise-release.apk` (`com.routewise.routewise`) matching Firebase SHA-1 certificate. |

### 2.4 Per-User Daily Quota Tiers (`RequestBudgetGuard`)

To prevent a single device from exhausting global free-tier API budgets while supporting full driving sessions:

| Quota Action | Guest Tier (`X-RouteWise-Client-Id`) | Signed-In Tier (Verified Firebase `uid`) |
| :--- | :---: | :---: |
| **Explore / Route Recommendations** | `60` / day (`GUEST_DAILY_EXPLORE_LIMIT`) | `180` / day (`USER_DAILY_EXPLORE_LIMIT`) |
| **Route Calculations & Alternatives** | `40` / day (`GUEST_DAILY_ROUTE_LIMIT`) | `120` / day (`USER_DAILY_ROUTE_LIMIT`) |
| **Destination Autocomplete Searches** | `50` / day (`GUEST_DAILY_SEARCH_LIMIT`) | `150` / day (`USER_DAILY_SEARCH_LIMIT`) |
| **Gemini Conversational Voice Turns** | `80` / day (`GUEST_DAILY_VOICE_LIMIT`) | `200` / day (`USER_DAILY_VOICE_LIMIT`) |

---

## 3. Zero-Cost Alternatives Evaluated & Adopted

During development, several industry-standard services were either unavailable without a credit-card billing account, retired upstream, or unsuitable for persistent cloud deployment. The table below documents every architectural substitution and why it succeeded:

| Requirement Area | Original / Paid Candidate | Why It Was Rejected or Replaced | Adopted Zero-Cost Alternative | Engineering Trade-Off & Mitigation |
| :--- | :--- | :--- | :--- | :--- |
| **Interactive Map SDK** | Google Maps SDK for Android | Requires Google Cloud Billing account with an active payment card, even for free monthly credits. | **MapLibre GL (`0.28.1`) + OpenFreeMap Vector Tiles** | Zero billing account, 60 fps vector rendering, multiple map themes (`Liberty`, `Bright`, `Light`), GeoJSON polyline tap detection. Added `resizeToAvoidBottomInset: false` to prevent Android VirtualDisplay keyboard ANR. |
| **Routing & Turn-by-Turn** | Google Routes API / Navigation SDK; later `api.openrouteservice.org` | Google Routes requires Cloud Billing; legacy `api.openrouteservice.org` returned `HTTP 410 Gone` after upstream retirement. | **HeiGIT OpenRouteService (`api.heigit.org/openrouteservice/v2/directions`) + `GeoapifyRoutingProvider` fallback** | Supports `Fastest`, `Shortest`, `Easiest` (turn-complexity scored), `avoid_tolls`, `avoid_highways`, and turn steps at \$0. Does not include live traffic congestion feeds — UI honestly hides traffic badges unless `trafficDataSource == 'live'`. |
| **POI Discovery & Geocoding** | Google Places API (New) | Per-request billing & mandatory Cloud Billing card. | **Geoapify Places v2 + Place Details + Geocoding Autocomplete** (proxied with geohash `TTLCache`) | 3,000 free daily credits without card; extracts real OSM tags (`cuisine`, `diet:*`, `opening_hours`, `wheelchair`, `internet_access`). |
| **Speech-to-Text & Text-to-Speech** | Google Cloud Speech-to-Text / Cloud TTS / OpenAI Whisper | Paid per-minute audio billing and network latency for every spoken prompt. | **Native Android `SpeechRecognizer` + `TextToSpeech` via Kotlin `MethodChannel`** | \$0 cost, zero network round-trip for TTS, hardware audio ducking via `USAGE_ASSISTANCE_NAVIGATION_GUIDANCE`, prefers local `Voice.QUALITY_HIGH`. Added OEM `0.0f` confidence handling for OPPO/ColorOS. |
| **Siri-Like Natural Voice Understanding** | Regex-only parser (too rigid) vs. Paid OpenAI GPT-4o API | Regex-only failed natural phrasing; OpenAI API requires prepaid billing. | **Hybrid Brain: Local `VoiceIntentParser` (< 5 ms) + Google AI Studio `gemini-2.5-flash` Free Tier** | Card-free Google AI Studio key stored strictly on Render backend; strict JSON schema + grounded top-5 candidates prevent hallucinations; instant local fallback if offline. |
| **Backend Hosting** | Oracle Cloud Always Free VM / Google Cloud Run | Oracle Cloud registration requires credit-card verification; Cloud Run requires Google Cloud Billing. | **Render Free Web Service (`render.yaml`)** | Card-free GitHub auto-deploy with automatic TLS. Free instances spin down after idle periods (handled gracefully by mobile health check & retry UI). |
| **Production Database** | Local SQLite on Render container | Render's container filesystem is ephemeral — redeployments wipe local `.db` files and lose user accounts/journeys. | **Neon Free Serverless PostgreSQL (`postgresql+psycopg` async)** | Persistent cloud Postgres at \$0 without card. Configured with PgBouncer `-pooler` connection string for runtime and `NEON_DIRECT_URL` for safe manual Alembic migrations. |
| **Authentication** | Firebase Phone OTP + Google Sign-In | Firebase Phone Auth (SMS OTP) requires upgrading from Spark to the paid Blaze plan. | **Firebase Spark Google Sign-In (RS256 verified) + First-Class Guest Mode** | 100% free Spark plan. Users can use every navigation/recommendation feature as a Guest (`X-RouteWise-Client-Id`) or sign in with Google to sync across devices and migrate guest data. |

---

## 4. Phase-by-Phase Implementation Journey

### Phase 0 & Phase 1 — Blueprint, Backend Core & Flutter Map Foundation
* **Commits:** `18711f3`, `1946cc4`, `444fd60`
* **What Was Built:**
  * Authored the master specification ([ROUTEWISE_COMPLETE.md](file:///C:/Users/Admin/Desktop/MainPro/MainProject/ROUTEWISE_COMPLETE.md)) establishing the zero-cost rule, provider-abstraction boundary, and 24 MVP acceptance criteria (`AC-01`..`AC-24`).
  * Built the FastAPI backend skeleton ([main.py](file:///C:/Users/Admin/Desktop/MainPro/MainProject/backend/app/main.py)), typed `Settings` ([config.py](file:///C:/Users/Admin/Desktop/MainPro/MainProject/backend/app/core/config.py)), async SQLAlchemy 2.x setup ([session.py](file:///C:/Users/Admin/Desktop/MainPro/MainProject/backend/app/db/session.py)), and Alembic initial migration (`0001_initial_schema`) creating all 9 relational tables (`users`, `user_preferences`, `consent_records`, `saved_places`, `recommendation_feedback`, `recommendation_impressions`, `journeys`, `journey_stops`, `usage_counters`).
  * Implemented `ProviderRegistry`, in-memory geohash `TTLCache`, `RequestBudgetGuard`, and `GET /api/v1/health`.
  * Bootstrapped the Flutter Android app (`com.routewise.routewise`) with Riverpod, Dio client, compile-time `AppConfig`, and `MapLibreMap` rendering OpenFreeMap vector tiles with compliant ODbL attribution.

### Phase 2 — Onboarding, User Preferences & Foreground GPS Tracking
* **Commit:** `efa95d8`
* **What Was Built:**
  * First-launch preference onboarding and persistent settings screen covering interest categories, `preferredRadiusMeters`, `pricePreference` (`budget`, `moderate`, `premium`, `any`), `dietaryPreferences`, `accessibilityNeeds`, `voiceAlertsEnabled`, and `alertFrequency`.
  * Backend `/api/v1/preferences` sync + local `SharedPreferences` persistence.
  * Foreground GPS tracking via `geolocator` (`LocationNotifier`) with graceful permission/GPS-off recovery (`LocationRecoveryCard`) and Android NDK subproject alignment in `android/build.gradle.kts`.

### Phase 3 — Proactive Explore Mode & Explainable Recommendation Engine
* **Commit:** `1050b75`
* **What Was Built:**
  * `DiscoveryService`, `RecommendationEngine` ([recommendation_engine.py](file:///C:/Users/Admin/Desktop/MainPro/MainProject/backend/app/services/recommendation_engine.py)), and `RankingService`: 7-factor weighted scoring (interest match, proximity/detour cost, Bayesian-shrunk rating, popularity, open-now bonus, novelty/diversity, and feedback affinity) producing human-readable explanations (`why_this`).
  * Map POI pins, recommendation cards, `PlaceDetailsSheet`, Saved & Dismissed feedback endpoints (`/api/v1/feedback`, `/api/v1/saved`), and offline last-good Explore cache fallback.

### Phase 4 — Destination Search, Corridor Sampling & Detour Costing
* **Commits:** `541f123`, `cede415`
* **What Was Built:**
  * Debounced (500 ms, minimum 3 characters) destination autocomplete backed by Geoapify Geocoding (`/api/v1/geocoding/search`).
  * Route corridor sampling along driving polylines, top-K candidate detour calculation, route polyline + destination marker rendering, and explicit Clear Destination confirmation dialog (Cancel preserves destination; Confirm returns cleanly to Explore Mode).
  * Resolved the Android emulator MapLibre soft-keyboard freeze (`resizeToAvoidBottomInset: false`).

### Phase 5 — Intermediate Stopovers, Advisory Guidance & Destination Invariant
* **Commit:** `c0ff3e4`
* **What Was Built:**
  * Enforced the **Destination Invariant** across backend (`Journey`, `JourneyStop`) and mobile (`JourneyNotifier`): `originalDestination` is stored separately from `activeTarget`, `orderedStops`, `completedStops`, and `skippedStops` — inserting, skipping, completing, or removing stopovers **never** overwrites the user's final destination.
  * Live GPS arrival detection for intermediate stops with automatic continuation to the next stop or `originalDestination`, off-route rerouting that preserves the last valid polyline if recalculation fails, and optional external Google Maps intent handoff (`routewise/navigation_handoff`).

### Phase 6 & Pre-Z8 Hardening — Zero-Cost Native Android Voice Assistant
* **Commits:** `a50f271`, `1ce1420`
* **What Was Built:**
  * Native Kotlin `SpeechRecognizer` (STT) and `TextToSpeech` (TTS) bridge in [MainActivity.kt](file:///C:/Users/Admin/Desktop/MainPro/MainProject/mobile/android/app/src/main/kotlin/com/routewise/routewise/MainActivity.kt) (`routewise/voice`) avoiding all cloud speech fees.
  * Hardened lifecycle management (`onPause`/`onStop` stops active mic/speech without breaking resume), concurrent permission-request guard, explicit TTS language/init handling, `CONFIDENCE_SCORES` forwarding for low-confidence utterance rejection (`AC-18`), and permanent mic-denial "Open App Settings" recovery.

### Phase 7 — Kerala Corridor Demo Scenarios & MVP Acceptance Suite
* **Commit:** `a52160c`
* **What Was Built:**
  * Curated demo scripts ([demo-scripts.md](file:///C:/Users/Admin/Desktop/MainPro/MainProject/docs/demo-scripts.md)) along Kerala's NH 85 corridor (`Kothamangalam` -> `Munnar`, `Kochi` -> `Perumbavoor`), limited-mode UX banners, and full `AC-01`..`AC-24` verification matrix ([mvp-acceptance-matrix.md](file:///C:/Users/Admin/Desktop/MainPro/MainProject/docs/mvp-acceptance-matrix.md)).

### Phase Z8 — Firebase RS256 Security, Native Google Sign-In, Sync & Privacy
* **Commits:** `c54c994`, `19a1a40`
* **What Was Built:**
  * Replaced claim-only JWT parsing with genuine cryptographic **RS256 verification** (`FirebaseRs256TokenVerifier` in [auth.py](file:///C:/Users/Admin/Desktop/MainPro/MainProject/backend/app/core/auth.py)) validating Google public X.509/JWKS signatures, `iss`, `aud` (`FIREBASE_PROJECT_ID`), `exp`, `sub`, and key rotation.
  * Native Android Firebase Authentication (`FirebaseAuthHelper.kt`) supporting Google Sign-In alongside zero-registration Guest Mode.
  * Idempotent Guest-to-Account migration (`POST /api/v1/account/migrate-guest`), cross-device preference/saved-place/feedback sync, versioned privacy consent (`/api/v1/account/consent`), JSON data export (`/api/v1/account/export`), and cascading zero-orphan account deletion (`DELETE /api/v1/account/me`).

### Production Cloud Deployment & Task 10 Neon PostgreSQL Cutover
* **Commits:** `222825d`, `7ea466d`, `0aaf0b2`, `076015b`, `a2b2222`, `0f053c5`, `a36d715`
* **What Was Built:**
  * Created Render Blueprint ([render.yaml](file:///C:/Users/Admin/Desktop/MainPro/MainProject/render.yaml)) and deployment guides ([deployment-render-neon.md](file:///C:/Users/Admin/Desktop/MainPro/MainProject/docs/deployment-render-neon.md), [sqlite-to-neon-migration.md](file:///C:/Users/Admin/Desktop/MainPro/MainProject/docs/sqlite-to-neon-migration.md)).
  * Added `postgresql+psycopg` async URL normalization, PgBouncer SSL compatibility, strict production validator (`_enforce_postgres_in_production`), database-probing `/api/v1/health` (`database="ok"`, `database_engine="postgresql"`), and the cross-platform Neon verification CLI ([verify_neon_postgres.py](file:///C:/Users/Admin/Desktop/MainPro/MainProject/backend/scripts/verify_neon_postgres.py)).
  * Initialized clean Neon schema (`0001_initial_schema`), verified live CRUD & cascade behavior, and cut over `https://routewise-backend-ct7w.onrender.com` without importing local dev fixtures.

### Phase Z9 — Journey Ownership Security & Signed Release APK Pipeline
* **Commits:** `692e9e2`, `ea7584c`
* **What Was Built:**
  * Bound `Journey.user_id` to the verified caller principal on creation, enforced cross-user `403`/`404` isolation on every journey read/mutate endpoint, and verified cascade deletion of journeys and stops upon account deletion.
  * Configured permanent release APK keystore signing via gitignored `mobile/android/key.properties` and verified release HTTPS `API_BASE_URL` guards.

### Physical-Device Stabilization, Map-First Driving Mode & Gemini Voice Agent
* **Commits:** `53347f4`, `197c299`, `766efea`, `4ee7f7a`, `ac0760d`, `e64c705`, `942baf3`, `e882a12`, `560413d`
* **What Was Built:**
  * **HeiGIT ORS + Geoapify Routing Fallback & Route Alternatives:** Added `POST /api/v1/routes/alternatives` supporting `Fastest`, `Shortest`, and `Easiest` routes, `avoid_tolls`, `avoid_highways`, standalone Route Preview before navigation, preserving the exact previewed route on `Start Navigation`, and map polyline tap-to-select (`controller.onLineTapped`).
  * **Map-First UI & Dedicated Driving Mode:** Added OpenFreeMap layer switcher, collapsible `ExploreBottomPanel`, separate preview stopovers (`DestinationState.plannedStops`), honest live-only traffic display, and **Dedicated Driving Mode** (hides preview/alternatives clutter during active navigation, displaying a compact top turn banner, 1–3 unobtrusive `DrivingRecommendationStrip` pills, and a compact `NavigationBottomBar` with remaining time, distance, ETA, and live GPS speed).
  * **Unified Preference-Driven Recommendation Engine:** Enforced strict straight-line `preferred_radius_meters`, continuous tangent-plane route chainage (`project_point_onto_polyline`), hard dietary/budget eligibility filtering (`_filter_by_dietary_and_budget`), full-radius `origin` discovery parity between Explore and Destination modes, separate `distance_from_current_gps_m` / `distance_along_route_m` / `detour_distance_m` metrics, and real OSM cuisine/dietary/facility/hours extraction.
  * **Hands-Free Gemini 2.5 Flash Voice Assistant:** Added `POST /api/v1/voice/converse` ([voice_agent_service.py](file:///C:/Users/Admin/Desktop/MainPro/MainProject/backend/app/services/voice_agent_service.py)), default foreground hands-free listening with `Listening`/`Speaking`/`Paused` status pill, local high-quality TTS voice selection, `RecommendationScope` filter restoration (`"Show all recommendations"`), rich factual place-detail answers, sequenced route+recommendation requests, and OPPO/ColorOS speech & proactive TTS fixes.

---

## 5. Complete Bug-Fixing & Real-Device Troubleshooting Chronicle

| # | Bug / Failure Observed | Root Cause Diagnosed | Exact Engineering Fix Implemented | Commit |
| :-: | :--- | :--- | :--- | :---: |
| **1** | **Android Emulator ANR Freeze** when tapping the destination search bar | Opening the soft keyboard resized the `Scaffold`, forcing MapLibre's `VirtualDisplay` platform view into a synchronous `SurfaceSync` deadlock. | Set `resizeToAvoidBottomInset: false` on `HomeMapScreen`'s `Scaffold` while keeping search overlay scrollable above the keyboard. | `cede415` |
| **2** | **Neon Async Verification Crash on Windows:** `Psycopg cannot use 'ProactorEventLoop'` | Python 3.13 on Windows defaults to `ProactorEventLoop`, which `psycopg` v3 async does not support. | Added a cross-platform selector event-loop helper (`asyncio.SelectorEventLoop(selectors.SelectSelector())` on Windows) and explicit `--inspect-only` / resumable `--init-and-verify` modes in [verify_neon_postgres.py](file:///C:/Users/Admin/Desktop/MainPro/MainProject/backend/scripts/verify_neon_postgres.py). | `a2b2222`<br>`0f053c5` |
| **3** | **Production Smoke Test Found Unowned Journeys (`Journey.user_id = NULL`)** | `POST /api/v1/journeys` created journey rows without binding the caller's resolved database `User.id`, preventing cascade cleanup and cross-user isolation. | Injected `resolve_principal` across all journey routes, assigned `user_id` on creation, enforced owner-only access across all stop/reroute/complete endpoints, and verified cascade delete on `DELETE /api/v1/account/me`. | `692e9e2` |
| **4** | **Geocoding Quota Bucket Shared / Ignored Signed-In Firebase Identity** | `/api/v1/geocoding/search` keyed quotas from raw headers instead of `resolve_principal`, and mobile guests previously lacked a persistent per-device ID. | Added persistent UUID `X-RouteWise-Client-Id` in `SharedPreferences` and wired `/api/v1/geocoding/search` through `resolve_principal` so signed-in users always use verified Firebase `uid` and guests get isolated per-device buckets. | `53347f4`<br>`197c299` |
| **5** | **OPPO A52 Physical Device: No Route Polyline, No Distance, No ETA** | Upstream `api.openrouteservice.org` had been retired and returned `HTTP 410 Gone`; mobile also lacked a standalone pre-journey Route Preview pipeline. | Migrated ORS base URL to HeiGIT (`https://api.heigit.org/openrouteservice/v2/directions`), added automatic `GeoapifyRoutingProvider` fallback, and built standalone `DestinationNotifier` Route Preview before `Start Navigation`. | `766efea` |
| **6** | **Selected Alternative Route Overwritten When Pressing "Start Navigation"** | `JourneyNotifier.startJourney()` evaluated `res.route ?? initialRoute`, letting the backend's default fastest route overwrite the user's selected `Shortest` or `Easiest` preview route, and TTS `isSpeaking` could stick on Android error callbacks. | Prioritized `initialRoute` when it has usable geometry; configured `USAGE_ASSISTANCE_NAVIGATION_GUIDANCE`, checked `tts.speak()` return codes, and handled `onError`/`onStop` idempotently in `MainActivity.kt`. | `766efea` |
| **7** | **Release APK Crash on Launch (`Bad state: Production/release builds require an HTTPS --dart-define=API_BASE_URL`)** | APK had been built with `--dart-define=ROUTEWISE_API_BASE_URL=...` instead of `AppConfig`'s `API_BASE_URL`, falling back to `http://10.0.2.2:8000` and tripping the production security guard. | Standardized release build command on `--dart-define=APP_ENV=production --dart-define=API_BASE_URL=https://routewise-backend-ct7w.onrender.com` without weakening HTTPS validation. | Build CLI fix |
| **8** | **Adding a Stop in Route Preview Prematurely Started Active Navigation & Static Traffic Shown as Live** | Adding a recommendation stop called `startJourney()` directly; `NavigationBottomBar` rendered approximated/static duration metadata as a traffic chip. | Introduced `DestinationState.plannedStops` so preview stopovers recalculate preview polylines without starting navigation; restricted traffic badge strictly to `trafficDataSource == 'live'`. | `ac0760d` |
| **9** | **Passed Places Appearing Along Sparse Highway Segments & Radius Expansion** | Nearest-vertex-index comparison failed on multi-kilometer straight highway segments, and a minimum 5 km lookahead clamp silently overrode small `preferred_radius_meters`. | Replaced vertex comparison with continuous tangent-plane polyline projection (`project_point_onto_polyline`) + `-80 m` GPS tolerance, removed minimum lookahead clamping, and enforced `haversine_meters(origin, place) <= preferred_radius_meters`. | `e64c705` |
| **10** | **Nearby Places Disappeared in Destination Mode & `"Show all recommendations"` Stayed Filtered** | Destination mode sampled `origin` (`idx == 0`) with a capped `2000 m` corridor (`limit=15`) instead of the user's `preferred_radius_meters`, conflated detour distance with GPS distance, and `recommendGeneral` did not clear temporary `focusCategory`. | Sampled `origin` (`idx == 0`) at full `preferred_radius_meters` (`limit=30`), separated `distance_from_current_gps_m` / `distance_along_route_m` / `detour_distance_m`, added `RecommendationScope`, and called `clearFocus()` on general recommendation intents. | `e882a12` |
| **11** | **OPPO A52 Live Screenshot: `Route unavailable (user_quota)` & `Limited mode (user_quota)`** | `GUEST_DAILY_ROUTE_LIMIT` was only `4`/day while `setDestination()` fired `fetchAlternatives` and `_fetchRouteFeed` in parallel (burning 2 route quota slots per tap). | Sequenced `await fetchAlternatives()` before `_fetchRouteFeed()` so `_fetchRouteFeed` reuses the resolved `routeGeometry` (cutting route calls by 50%), and raised guest daily caps to `40` route / `60` explore / `50` search / `80` voice (`120`/`180`/`150`/`200` signed-in). | `560413d` |
| **12** | **Live Render `/api/v1/voice/converse` Falling Back (`fallback_used: true`) Despite Valid `GEMINI_API_KEY`** | `gemini-2.5-flash` enables internal reasoning ("thinking") tokens by default, which consumed `maxOutputTokens: 256` and truncated the structured JSON payload (`finishReason: MAX_TOKENS`). | Added `"thinkingConfig": {"thinkingBudget": 0}` + `maxOutputTokens: 512` and non-thought part selection in [voice_agent_service.py](file:///C:/Users/Admin/Desktop/MainPro/MainProject/backend/app/services/voice_agent_service.py). Verified live on Render (`provider_used: "gemini"`, `fallback_used: false`). | `560413d` |
| **13** | **OPPO A52 Voice Rejecting Most Inputs & Proactive Recommendations Not Announcing** | (a) ColorOS `SpeechRecognizer` emits `0.0f` placeholder confidence scores, which `< 0.5` rejected; (b) continuous background mic listening blocked `announceEligibleRecommendation` and pending `_autoResumeTimer` cut off TTS; (c) simultaneous startup GPS + Mic dialogs collided on Android. | Ignored `<= 0.0f` placeholder confidence in `MainActivity.kt` & extended `RecognizerIntent` silence timeouts; cancelled `_autoResumeTimer` at start of `_reply()`; allowed proactive TTS to preempt idle empty-transcript background listening; sequenced Location permission before Mic permission. | `560413d` |

---

## 6. Verification Status, Build Commands & Remaining Backlog

### 6.1 Current Automated & Live Production Verification (`560413d`)

* **Backend Lint (`ruff check .`):** All checks passed (`0` issues).
* **Backend Test Suite (`pytest`):** **84 / 84 passed** (covering RS256 auth, guest/user quota isolation, continuous chainage passed-place exclusion, radius/dietary/budget gates, Explore vs. Destination parity, journey ownership & cascade delete, HeiGIT ORS + Geoapify fallback, and Gemini 2.5 Flash thinking-disabled structured output).
* **Flutter Static Analysis (`flutter analyze`):** **0 issues**.
* **Flutter Test Suite (`flutter test`):** **69 / 69 passed** (covering map-first UI, Dedicated Driving Mode, preview stopovers, Destination Invariant, live-only traffic badge, hands-free voice state machine, `0.0` confidence acceptance, proactive TTS preemption, and sequenced destination route/feed calls).
* **Live Render Production Verification (`https://routewise-backend-ct7w.onrender.com`):**
  * `GET /api/v1/health` -> `200 OK` (`database: "ok"`, `database_engine: "postgresql"`, `environment: "production"`).
  * `POST /api/v1/routes/alternatives` -> `200 OK` (distinct driving alternatives with valid GeoJSON geometry, distance, and duration).
  * `POST /api/v1/recommendations/route` -> `200 OK` (`limited_mode: false`, populated GPS distance, along-route distance, detour metrics, and explanations).
  * `POST /api/v1/voice/converse` -> `200 OK` (`provider_used: "gemini"`, `fallback_used: false`).

### 6.2 Canonical Production APK Build & Install Commands

```powershell
# 1. Build signed production APK pointing to live Render + Neon backend
cd C:\Users\Admin\Desktop\MainPro\MainProject\mobile
flutter build apk --release --dart-define=APP_ENV=production --dart-define=API_BASE_URL=https://routewise-backend-ct7w.onrender.com

# 2. Copy distributable named artifact
Copy-Item build\app\outputs\flutter-apk\app-release.apk build\app\outputs\flutter-apk\RouteWise-release.apk -Force

# 3. Install onto connected Android device via USB debugging
adb install -r build\app\outputs\flutter-apk\RouteWise-release.apk
```

### 6.3 Remaining Production Backlog (Post-`560413d`)

1. **Privacy Policy Text Refresh (`privacy_policy_version` bump):** Update [privacy-policy.md](file:///C:/Users/Admin/Desktop/MainPro/MainProject/docs/privacy-policy.md) to explicitly reflect default foreground hands-free listening (previously described as tap-to-speak) and server-side text transcript routing to Gemini (`gemini-2.5-flash`).
2. **Active Journey Process-Death Hydration:** Hydrate active in-progress `JourneyControllerState` from `GET /api/v1/journeys/{id}` if Android kills the backgrounded Flutter activity mid-drive.
3. **Configurable Dwell-Time Confirmation at Intermediate Stops:** Add an optional dwell timer alongside proximity arrival detection so passing closely along a highway frontage road cannot prematurely mark a stop completed.
4. **GitHub Actions CI Workflow:** Automate `ruff check`, `pytest`, `flutter analyze`, and `flutter test` on every pull request to `main`.

