# RouteWise v2 — Product Requirements Specification

**Document ID:** `ROUTEWISE_PRODUCT_REQUIREMENTS`  
**Phase / Task:** Phase 0 — Task 0.2 (`[NEW-V2]` Specification — Not Yet Implemented)  
**Target Directory:** `routewise_v2/` (v1 root `backend/` and `mobile/` remain read-only reference)  
**Platform:** Android-first (Flutter / Dart / Riverpod + FastAPI / PostgreSQL / Google Maps Platform)

---

## 1. Product Vision & Core Value Proposition

RouteWise is a **proactive, context-aware, voice-first, interest-aware travel assistant**. Unlike conventional map search apps that wait for manual queries, RouteWise continuously understands the user's location, movement, route, and personal interests, automatically selecting and announcing genuinely suitable places along the trip while letting the driver add intermediate stops **without ever losing the original destination**.

### Three Intelligence Pillars
1. **Travel Intelligence:** Validated GPS, movement state, Google Maps display, Routes API calculation, traffic-aware ETAs, exact detour calculation via Routes Matrix, and stopover journey management.
2. **Personalisation Intelligence:** Controlled 2-level interest taxonomy, manual preferences ("My Interests"), recency-decayed in-app learning, optional authorised external signals (Share-to-RouteWise, user exports, `[UNVERIFIED]` YouTube Data Portability), and strict personalisation-off fallback (`S = B`).
3. **Voice Intelligence:** Proactive announcements gated by score/confidence/margin/look-ahead/cooldown, navigation-priority TTS, push-to-talk speech recognition with text fallback, multi-turn follow-up context, and mandatory user confirmation before any consequential journey or profile change.

---

## 2. Operating Modes & Core Functional Requirements (`[NEW-V2]`)

### 2.1 Explore Mode (No Destination)
- **FR-EXP-01:** Operates without requiring a destination; discovers nearby POIs around the user's validated GPS fix using Google Places API (New) `searchNearby`.
- **FR-EXP-02:** Uses user's saved radius, explicit preferences, and active interest profile; adaptive widening never exceeds `user.preferred_radius_meters`.
- **FR-EXP-03:** Must **never** claim a place is `"ahead on your route"` when no route exists; displays and speaks straight-line nearby distance clearly.
- **FR-EXP-04:** Supports proactive voice announcements subject to Stage 8–9 gates (score, confidence, winner margin, `100 m – 1500 m` window, cooldown).

### 2.2 Destination Mode (Route Known)
- **FR-DST-01:** User selects a destination via Places API (New) Autocomplete/Text Search or voice (`"Take me to..."`).
- **FR-DST-02:** Backend computes route(s) via Google Routes API `computeRoutes` (polyline, distance, duration, steps, traffic-aware duration where approved).
- **FR-DST-03:** Discovers route-biased candidates via Places API (New) Text Search with `searchAlongRouteParameters`, applies corridor filtering, excludes passed places when moving, and calculates **exact road-network insertion detours** (`computeRouteMatrix` / `computeRoutes`) for shortlisted candidates.
- **FR-DST-04:** Clearly distinguishes three separate measures in API, UI, and speech: (1) straight-line GPS distance, (2) along-route ahead distance, and (3) exact road detour time/distance.
- **FR-DST-05:** Previewing a destination or adding planned stops in preview never auto-starts active navigation; clearing destination requires explicit confirmation.

### 2.3 Journey & Stopover Invariant
- **FR-JRN-01 (Destination Invariant — `I-3`):** Maintain `original_destination`, `active_target`, `stops[]`, `completed_stop_ids[]`, `skipped_stop_ids[]`, and `current_route` independently. Adding, skipping, completing, or removing intermediate stops **never** overwrites `original_destination`.
- **FR-JRN-02 (Confirmation Gate — R12 / `I-2`):** Selecting or announcing a POI never mutates the journey. Adding/removing stops or changing destination requires explicit user tap or spoken confirmation (**silence is not consent**).
- **FR-JRN-03 (Transactional Failure Recovery):** If rerouting fails on a stop change, preserve the last valid route, stops, and `original_destination` intact with zero partial mutation and a clear error message.
- **FR-JRN-04:** Completing or skipping a stop automatically advances `active_target` to the next pending stop, and finally to `original_destination`.

### 2.4 Personalisation, Preferences & Feedback
- **FR-PER-01:** Controlled, data-driven 2-level taxonomy (`category/subcategory` with aliases, e.g. `nature/waterfalls` canonical, `adventure/waterfalls` alias; unmapped named POIs retained as `unmapped`).
- **FR-PER-02:** Users can view, add, edit, confirm/reject inferred interests, toggle `personalisation_enabled`, and delete derived/imported personalisation data (`DELETE /v1/interests/data`) from the Flutter "My Interests" & Privacy screens.
- **FR-PER-03:** Disabling personalisation (`personalisation_enabled = false`) disables **both** $\alpha$ and negative personalisation penalty $\beta\pi$, yielding exact travel-only ranking ($S = B$).
- **FR-PER-04:** In-app learning supports `like`, `dislike`, `not_interested`, `saved`, `skipped`, `opened`, and `visited`. A single skipped announcement is **never** treated as a dislike.
- **FR-PER-05:** Optional external integrations (Share-to-RouteWise `ACTION_SEND`, user-export upload, `[UNVERIFIED]` YouTube Data Portability, restricted IG/FB stubs) are disabled by default behind feature flags, require independent consent, and fail independently (R11).

### 2.5 Voice-First Interaction
- **FR-VOC-01:** Proactive TTS announcements (Mode A) and push-to-talk voice commands (Mode B) with mandatory touch and text alternatives. Hands-free continuous listening (Mode C) is disabled by default (`FEATURE_HANDS_FREE_VOICE=false`).
- **FR-VOC-02:** Navigation instructions always take priority over recommendation announcements.
- **FR-VOC-03:** Follow-up context resolves `"it"` / `"that one"` to the active recommendation within a TTL window; all factual answers come exclusively from verified backend/service data (R9).

### 2.6 Authentication & Privacy
- **FR-AUT-01:** Full Guest Mode (no mandatory sign-up) + Firebase Google Sign-In (RS256 verified) with cross-device sync, guest-to-account migration, JSON export, and zero-orphan account deletion.
- **FR-PRV-01:** Raw imported external histories are discarded immediately after extraction (`0-day` retention); derived interests and minimal in-app activity signals follow configurable `180-day` retention and immediate user deletion. No sensitive personal traits are ever inferred or stored (R15).

---

## 3. Non-Functional Requirements & Constraints

- **NFR-01 (Honesty — R9):** Missing ratings, prices, opening hours, photos, or detours remain `null`/unknown in DB, API, UI, and speech.
- **NFR-02 (Hard Constraint Priority — R10 / `I-1`):** Hard eligibility filters (detour cap, budget, strict diet, closed at ETA, suppressed, excluded category) can never be overridden by personalisation.
- **NFR-03 (Determinism — `I-4`):** Identical inputs + versioned config produce byte-identical ranked output.
- **NFR-04 (Google Maps Zero-Spend Engineering — R19–R22):** Separate restricted Android vs Server API keys, explicit named `X-Goog-FieldMask` profiles (never `*`), Google Cloud Console daily quotas, PostgreSQL-persisted per-SKU & matrix-element budgets, and strict Google Maps ToS display/storage compliance.
- **NFR-05 (Independent Failure — R11):** Failure of Places quota, Routes API, Matrix elements, profile DB, social connectors, or STT degrades cleanly without crashing the app.
- **NFR-06 (Verification — Phase 8.9):** No personalisation quality claims without recorded offline evaluation metrics (`Precision@1`, `Precision@K`, `Recall@K`, `NDCG@K`, `MRR`, `0` constraint violations) across Profiles A–D.

---

## 4. Phase Acceptance Criteria Summary

A release candidate is complete only when all 13 phases pass automated backend (`ruff check`, `ruff format --check`, `pytest`) and Flutter (`dart format`, `flutter analyze`, `flutter test`, Android build) checks, offline evaluation proves standard vs personalised ranking across Profiles A–D with zero constraint violations, Google Cloud billing SKU reports confirm no unintended charges, and physical Android road testing validates location, map, routes, discovery, voice, announcements, stopovers, and rerouting.

