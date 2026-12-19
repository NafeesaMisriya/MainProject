# RouteWise v1 Audit — Database Schema & API Contracts

**Task:** Phase 0 — Task 0.1 (Read-Only v1 Audit)  
**Sources Verified:**
- [0001_initial_schema.py](file:///C:/Users/Admin/Desktop/MainPro/MainProject/backend/migrations/versions/0001_initial_schema.py)
- [user.py](file:///C:/Users/Admin/Desktop/MainPro/MainProject/backend/app/models/user.py), [place.py](file:///C:/Users/Admin/Desktop/MainPro/MainProject/backend/app/models/place.py), [journey.py](file:///C:/Users/Admin/Desktop/MainPro/MainProject/backend/app/models/journey.py), [usage.py](file:///C:/Users/Admin/Desktop/MainPro/MainProject/backend/app/models/usage.py)
- [router.py](file:///C:/Users/Admin/Desktop/MainPro/MainProject/backend/app/api/v1/router.py) & `backend/app/api/v1/*.py`

---

## 1. v1 Database Schema (`Alembic revision: 0001_initial_schema`, 9 Tables)

| Table | Primary Columns & Relationships | V2 Gap Analysis |
|---|---|---|
| `users` | `id (UUID PK)`, `firebase_uid (unique idx — stores Firebase UID OR guest client key)`, `display_name`, `tier (guest\|user)`, timestamps | Clean base pattern; v2 should separate `auth_subject` / `guest_client_id` cleanly rather than overloading `firebase_uid`. |
| `user_preferences` | `user_id (unique FK CASCADE)`, JSON `categories`, `preferred_radius_meters`, `price_preference`, JSON `dietary_preferences`, JSON `accessibility_needs`, `voice_alerts_enabled`, `alert_frequency` | Missing `personalisation_enabled`, `excluded_categories`, `max_detour_minutes`, and structured budget band. |
| `consent_records` | `id`, `user_id (FK CASCADE)`, `policy_version`, `accepted_at` | **Insufficient for v2:** lacks `platform`, `purpose`, `scopes`, `status`, and `withdrawn_at` for granular per-purpose consent. |
| `saved_places` | `id`, `user_id (FK CASCADE)`, `place_id`, `provider`, `collection`, `user_note`, `created_at` | Compliant with Google Maps ToS (stores `place_id` + user note, NOT restricted Google coordinates/details). |
| `recommendation_feedback` | `id`, `user_id (FK CASCADE)`, `place_id`, `category`, `action (saved\|dismissed\|selected\|irrelevant\|visited)`, `created_at` | Missing `recommendation_id` and v2 actions (`like`, `dislike`, `not_interested`, `skipped`, `opened`). |
| `recommendation_impressions` | `id`, `session_id`, `place_id`, `shown_at`, `alert_sent_at` | Not linked to `user_id` or `journey_id`; lacks full v2 `recommendation_events` lifecycle states (`discovered -> ... -> visited|expired`). |
| `journeys` | `id`, `user_id (nullable FK CASCADE)`, `mode`, `original_destination_*`, `active_target_*`, `route_polyline (Text JSON)`, `status` | **Google Maps ToS warning for v2:** persisting Google Routes `route_polyline` JSON long-term in PostgreSQL must be audited against Google Maps ToS Section 3.2.3; store only permitted IDs/active-session ephemeral state. |
| `journey_stops` | `id`, `journey_id (FK CASCADE)`, `place_id`, `name`, `latitude`, `longitude`, `sequence`, `status (pending\|active\|completed\|skipped)`, `added_at`, `completed_at` | Same Google ToS check: `lat/lng` from Google Places cannot be stored indefinitely (`<= 30 days` max); keep `place_id` authoritative and purge/refresh stale coords. |
| `usage_counters` | `id`, `user_id`, `usage_date`, `endpoint_group`, `count`, unique `(user_id, usage_date, endpoint_group)` | **Dead/unused table in v1 runtime!** `RequestBudgetGuard` uses Python dicts in RAM only. v2 MUST persist Google API SKU + matrix-element usage in PostgreSQL! |

### Tables Completely Missing in v1 (Required in v2)
- `user_interests` (`user_id`, `category`, `subcategory`, `score`, `confidence`, `sources`, `last_observed_at`, `user_confirmed`, `active`)
- `user_personalisation_settings` (`user_id`, `personalisation_enabled`, `updated_at`)
- `user_activities` (`user_id`, `source`, `activity_type`, `category`, `keyword`, `confidence`, `occurred_at`, `processed_at`, `dedupe_key`)
- `connected_accounts` (`user_id`, `platform`, `provider_subject_id`, `status`, encrypted token reference, expiry/disconnect timestamps)
- `recommendation_events` (lifecycle tracking separate from place records)
- `place_suppressions` (`user_id`, `place_id`, `reason`, `suppressed_until`)
- `provider_usage_ledger` (persistent Google Maps Platform per-SKU & matrix-element accounting)

---

## 2. v1 REST API Contract Inventory (Prefix: `/api/v1`, 30 Endpoints)

| Module | Endpoints | Auth / Identity | Notes for v2 |
|---|---|---|---|
| `health.py` | `GET /api/v1/health` (plus root `GET /health`) | Public | Probes DB `SELECT 1`, reports `database_engine` (`postgresql`/`sqlite`) |
| `account.py` | `GET /account/me`, `POST/GET /consent`, `GET /account/export`, `DELETE /account/me`, `POST /account/migrate-guest` | `resolve_principal` (Bearer RS256 or `X-RouteWise-Client-Id`) | Clean cascade deletion & guest migration pattern; extend consent for per-purpose records |
| `preferences.py` | `GET /preferences`, `PUT /preferences` | `resolve_principal` | Flat preferences only; v2 adds `/v1/interests/profile` & `/v1/interests/data` |
| `recommendations.py` | `POST /recommendations/explore`, `POST /recommendations/more`, `POST /recommendations/route` | `resolve_principal` | Missing `recommendation_id`, `B`, `I`, `alpha_used`, `beta_eff`, `eligibility_flags`, `fallback_used`, and `/v1/recommendations/personalized` |
| `routes.py` | `POST /routes/alternatives` | `resolve_principal` | Backed by ORS/Geoapify; v2 replaces with Google Routes API adapter |
| `places.py` | `GET /places/{place_id}` | `resolve_principal` | Backed by Geoapify; v2 replaces with Google Places API (New) Place Details with explicit field mask |
| `geocoding.py` | `GET /geocoding/search` | `resolve_principal` | Backed by Geoapify; v2 uses Google Places Autocomplete / Text Search |
| `feedback.py` | `POST /feedback/recommendations`, `GET/DELETE /saved-places`, `DELETE /feedback/dismissed` | `resolve_principal` | v2 adds `POST /v1/recommendations/feedback` with full feedback enum & suppression window |
| `journeys.py` | `POST ""`, `GET /{id}`, `POST /{id}/stops`, `POST /{id}/stops/{sid}/complete\|skip`, `DELETE /{id}/stops/{sid}`, `POST /{id}/stops/reorder`, `POST /{id}/reroute`, `POST /{id}/replace-destination`, `POST /{id}/clear` | `resolve_principal` (owner-checked) | Good ownership isolation; v2 makes stop/reroute mutations transactional |
| `voice.py` | `POST /voice/converse` | `resolve_principal` | Gemini conversational planner; v2 uses deterministic rules first and keeps optional LLM disabled by default |

