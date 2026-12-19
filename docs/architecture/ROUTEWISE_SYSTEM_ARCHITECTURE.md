# RouteWise v2 — System Architecture Specification

**Document ID:** `ROUTEWISE_SYSTEM_ARCHITECTURE`  
**Phase / Task:** Phase 0 — Task 0.2 (`[NEW-V2]` Specification — Not Yet Implemented)  
**Target Directory:** `C:\Users\Admin\Desktop\MainPro\MainProject\routewise_v2\`

---

## 1. High-Level System Architecture (`[NEW-V2]`)

```mermaid
flowchart TD
    subgraph Mobile["routewise_v2/mobile (Flutter Android + Riverpod)"]
        UI["Screens: Home/Explore | Navigation | Route Preview | My Interests | Connect Accounts | Privacy & Settings"]
        GMap["Google Maps for Flutter (google_maps_flutter)\nAndroid-Restricted Maps SDK Key ONLY"]
        NavPOC["Optional Native Kotlin Bridge\nGoogle Navigation SDK for Android (Task 1.4 POC — Disabled by Default)"]
        Providers["Riverpod Providers\nlocation | map | explore | destination | journey | recommendations | interests | voice | auth"]
        VoiceClient["SpeechService (speech_to_text) + TtsService (flutter_tts)\nPriority Queue: Nav > Urgent > Direct Reply > Arrival > Rec"]
        Share["Android ACTION_SEND (text/plain) Share Sheet Receiver (Phase 12)"]
    end

    subgraph Backend["routewise_v2/backend (Python / FastAPI — Modular Monolith)"]
        Auth["Auth & Principal Dependency\nFirebase RS256 Verifier + Guest Client ID"]
        UsageGuard["Persistent Google Usage Guard\nPostgreSQL Per-SKU & Matrix-Element Ledger"]
        PlacesAdp["Google Places API (New) Adapter\nNearby | Text+SearchAlongRoute | Autocomplete | Details\nExplicit Named X-Goog-FieldMask Profiles"]
        RoutesAdp["Google Routes API Adapter\nCompute Routes | Compute Route Matrix"]
        CoreSvc["Authoritative Core Services\nDiscoveryService | RoutingService | JourneyService (Transactional)"]
        RankSvc["Authoritative Recommendation & Personalisation Engine\nDedupe -> Stage 3 Hard Filter -> 6-Factor B -> Cosine I -> S -> Best-POI Gate"]
        ProfileSvc["Interest Profile, Learning & Consent Services\nTaxonomy | Noisy-OR Decay | Negative Suppression | Optional Connectors"]
        VoiceSvc["Voice Intent / Context Support (Optional Sandboxed LLM OFF by Default)"]
    end

    subgraph Storage["PostgreSQL (Neon) + Ephemeral Cache"]
        DB["Neon PostgreSQL (SQLAlchemy 2 Async + Alembic)\nusers, user_preferences, user_interests, user_activities, connected_accounts,\nconsent_records, saved_places, recommendation_feedback, recommendation_events,\nplace_suppressions, journeys, journey_stops, provider_usage_ledger"]
        Cache["In-Process TTLCache\nUser Profiles, Vectors, Taxonomy (NEVER OAuth tokens or ToS-restricted Google content)"]
    end

    subgraph Google["Google Maps Platform (Billing-Linked, Quota-Guarded)"]
        GSDK["Maps SDK for Android"]
        GPlaces["Places API (New)"]
        GRoutes["Routes API"]
    end

    UI --> GMap -->|"Android Key (Maps SDK Only)"| GSDK
    UI -.->|"If POC Approved"| NavPOC
    UI --> Providers
    Providers --> VoiceClient
    Share --> Providers
    Providers -->|"HTTPS JSON + Bearer Token + X-RouteWise-Client-Id"| Auth
    Auth --> CoreSvc & RankSvc & ProfileSvc & VoiceSvc
    CoreSvc --> UsageGuard
    UsageGuard --> PlacesAdp & RoutesAdp
    PlacesAdp -->|"Backend Key + FieldMask"| GPlaces
    RoutesAdp -->|"Backend Key + FieldMask"| GRoutes
    CoreSvc & RankSvc & ProfileSvc & UsageGuard --> DB
    ProfileSvc --> Cache
```

---

## 2. Responsibility Boundaries & Architectural Rules

1. **One Authoritative Service Per Domain (Rule R5):** Exactly one `DiscoveryService`, one `RoutingService`, one `JourneyService`, one `RecommendationPipeline`, one `InterestProfileService`, and one Google adapter per API (`maps_places_client.py`, `routes_client.py`).
2. **Server-Side Ranking Authority:** All filtering, scoring, cosine similarity, tie-breaking, and Best-POI selection decisions execute deterministically on the FastAPI backend. Flutter owns rendering, GPS tracking, speech I/O, announcement playback, and user confirmation UX.
3. **Google Maps Platform Compliance (Rules R19–R22):**
   - Google Maps content is displayed **exclusively** on Google Maps (`google_maps_flutter`).
   - Backend key (`GOOGLE_MAPS_BACKEND_API_KEY`) never enters Flutter code or APK assets.
   - Named `X-Goog-FieldMask` profiles (`DISCOVERY_MINIMAL`, `DISCOVERY_WITH_ROUTING`, `PLACE_DETAILS_BASIC`, `PLACE_DETAILS_ENRICHED`) live centrally in `providers/google_maps/field_masks.py` and are verified against Google's SKU table in Task 1.2.
   - `provider_usage_ledger` persists per-SKU requests and Route Matrix elements in PostgreSQL so Render restarts never reset spending protection.
   - Only ToS-permitted identifiers (`place_id`) and user-owned records (`saved_places`, `user_interests`, `recommendation_feedback`) are persisted long-term; restricted Google Place metadata is kept ephemeral and re-fetched when required.
4. **Fail-Soft Modularity (Rule R11):** Personalisation runs as a post-processor on already-retrieved candidates (zero extra Google API calls). Any personalisation failure sets `alpha = 0, beta_eff = 0, fallback_used = true` and returns standard travel ranking (`S = B`). External social connectors are disabled by default and fail independently.

---

## 3. Consolidated v2 Backend REST API Surface (`/v1/*`)

| Group | Endpoints | Responsibility |
|---|---|---|
| **Health** | `GET /v1/health` | Liveness + PostgreSQL `SELECT 1` probe + provider budget status summary |
| **Account & Privacy** | `GET /v1/account/me`, `POST/GET /v1/account/consent`, `DELETE /v1/account/consent/{id}`, `GET /v1/account/export`, `DELETE /v1/account/me`, `POST /v1/account/migrate-guest` | Auth profile, granular per-purpose consent, export, zero-orphan deletion, guest migration |
| **Preferences & Interests** | `GET/PUT /v1/preferences`, `GET/PUT /v1/interests/profile`, `DELETE /v1/interests/data` | Travel constraints, manual/inferred interests, personalisation toggle, cache-clearing deletion |
| **Discovery & Ranking** | `POST /v1/recommendations/personalized`, `POST /v1/recommendations/feedback` | Unified Explore/Destination discovery + 6-factor `B` + cosine `I` + Best-POI decision + feedback ingestion |
| **Routing & Places** | `POST /v1/routes/compute`, `GET /v1/places/autocomplete`, `GET /v1/places/{place_id}` | Routes API wrapper, session-token autocomplete, field-masked Place Details |
| **Journeys** | `POST /v1/journeys`, `GET /v1/journeys/{id}`, `POST /v1/journeys/{id}/stops`, `POST /v1/journeys/{id}/stops/{sid}/complete\|skip`, `DELETE /v1/journeys/{id}/stops/{sid}`, `POST /v1/journeys/{id}/reroute`, `POST /v1/journeys/{id}/replace-destination`, `POST /v1/journeys/{id}/clear` | Owner-isolated, transactional stopover & Destination Invariant management |
| **Integrations (Phase 12)** | `GET /v1/integrations`, `POST /v1/integrations/{youtube\|instagram\|facebook}/connect`, `DELETE /v1/integrations/{platform}`, `POST /v1/interests/import`, `POST /v1/interests/shared-content` | Feature-flagged external connectors, Share-to-RouteWise URL pipeline, validated export uploads |
| **Voice (Optional)** | `POST /v1/voice/intent` | Optional server-side structured intent parsing (LLM fallback OFF by default) |

---

## 4. Target Directory Layout (`routewise_v2/`)

Mirrors Plan Section 2.4 (`routewise_v2/backend/`, `routewise_v2/mobile/`, `routewise_v2/docs/`). Empty placeholder modules will **not** be created prematurely — each module is created only in its approved phase/task.

