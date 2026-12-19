# RouteWise v2 — Privacy, Security & Google Cost Governance Specification

**Document ID:** `ROUTEWISE_PRIVACY_AND_SECURITY`  
**Phase / Task:** Phase 0 — Task 0.2 (`[NEW-V2]` Specification — Not Yet Implemented)

---

## 1. Authentication & User Isolation

- **Session Identity:** Authenticated requests carry a Firebase ID token verified cryptographically via RS256 against Google's public X.509 certificates (`iss`, `aud = FIREBASE_PROJECT_ID`, `exp`, `sub`, `kid` rotation). Guest Mode uses a persisted per-install `X-RouteWise-Client-Id` UUID with isolated guest ownership.
- **Strict Anti-Spoofing:** Backend services **never** accept `user_id` from request bodies or query parameters; ownership of interests, activities, consents, saved places, feedback, and journeys is enforced solely from the resolved principal.

---

## 2. Granular Consent & Data Minimisation

### 2.1 Separate, Per-Purpose Consent (`consent_records`)
Every optional data-processing purpose requires its own plain-language explanation, timestamped `consent_records` row (`user_id`, `platform`, `purpose`, `scopes`, `status`, `policy_version`, `granted_at`, `withdrawn_at`), and independent withdrawal control:
1. Location processing (foreground GPS for travel context).
2. Voice input processing (microphone STT on user action).
3. In-app activity learning (`user_activities`).
4. Personalised recommendation processing (`personalisation_enabled`).
5. Optional external sources (each separate: Share-to-RouteWise, User Export Upload, YouTube, Instagram, Facebook).

### 2.2 Retention & Deletion Policy (`DEC-08`)
| Data Class | Retention Policy | Storage & Deletion Rules |
|---|---|---|
| **Raw imported external activity** (YouTube archives, uploaded files, fetched shared-URL HTML/metadata) | **`0 days` (immediate discard)** | Parsed in bounded memory/sandbox to extract taxonomy signals, then immediately discarded. Never stored in PostgreSQL or written to logs. |
| **Derived interest signals & minimal in-app `user_activities`** (category, signal type, timestamp, `dedupe_key`) | **Up to `180 days`** (configurable via `DERIVED_INTEREST_RETENTION_DAYS`) | Subject to exponential recency decay. Immediately purgeable via `DELETE /v1/interests/data?scope=all\|derived\|imported` with mandatory cache invalidation. |
| **Sensitive personal traits** (Rule R15: health, religion, political views, sexual orientation, protected attributes) | **FORBIDDEN (`0` stored)** | Enforced via automated deny-list filter and regression tests; never inferred or persisted. |
| **Account deletion (`DELETE /v1/account/me`)** | Immediate zero-orphan cascade | Deletes user, preferences, interests, activities, consents, connected accounts, saved places, feedback, recommendation events, suppressions, journeys, and stops; invalidates all caches. |

> **Legal Review Checkpoint:** Applicable Indian data-protection law (DPDP Act and commencement rules) must undergo human legal review before any public production release.

---

## 3. Secret Handling, OAuth & Input Safety

- **Zero Secrets in Git / Logs / Flutter:** No API keys, OAuth client secrets, encryption keys, DB URLs, or tokens in source control, tests, task reports, or logs. Log redaction scrubs `Authorization`, `X-Goog-Api-Key`, tokens, and raw user URLs.
- **OAuth Token Encryption:** Any future backend-only OAuth tokens are encrypted at rest using `TOKEN_ENCRYPTION_KEY` from environment/secret manager (never stored in the DB or general `TTLCache`).
- **SSRF & Upload Protection (Phase 12):**
  - `POST /v1/interests/shared-content`: HTTPS scheme only, domain allow-list, DNS resolution check blocking private/loopback/link-local/metadata IP ranges (SSRF guard), strict timeout, redirect cap, response size cap, and rate limit.
  - `POST /v1/interests/import`: Strict MIME/extension allow-list, max upload size, zip-bomb expansion ratio & entry-count limits, bounded parse time.
- **Anti-Scraping Guarantee (Rule R14):** Never scrape social platforms, store passwords, reuse session cookies, or call unofficial endpoints.

---

## 4. Google Maps Platform Security, Billing & Terms Governance

1. **Key Separation (Rule R19):**
   - `GOOGLE_MAPS_ANDROID_API_KEY`: Restricted in Google Cloud Console to Android package `com.routewise.routewise` + signing SHA-1 fingerprint + **Maps SDK for Android ONLY**.
   - `GOOGLE_MAPS_BACKEND_API_KEY`: Backend-only (never in Flutter/APK), restricted to **Places API (New) + Routes API ONLY** (Navigation SDK disabled until Task 1.4 POC approval).
   - Separate lower-quota development key for local testing.
2. **Hard Spending Safeguards (Rule R20):**
   - **Budget alerts are notifications, NOT hard caps.**
   - Combine (a) Google Cloud Console **daily API quotas** per service/method set safely below the applicable monthly free threshold (published India thresholds: `70,000` Essentials / `35,000` Pro / `7,000` Enterprise — re-verified in Task 1.1–1.2), AND (b) RouteWise's **PostgreSQL-persisted `provider_usage_ledger`** tracking requests AND Route Matrix elements per SKU/day/month.
   - When an application budget cap is reached, optional discovery stops cleanly and returns `limited_mode=true` (never silent failure, never unbounded billing).
3. **Explicit Field Masks (Plan Sec. 3.5):** Never send `X-Goog-FieldMask: *`. Maintain four named profiles (`DISCOVERY_MINIMAL`, `DISCOVERY_WITH_ROUTING`, `PLACE_DETAILS_BASIC`, `PLACE_DETAILS_ENRICHED`) with verified SKU classifications.
4. **Google Content Display & Storage Rules (Rules R21–R22):**
   - Display Google Places/Routes outputs exclusively on Google Maps (`google_maps_flutter`) with required Google attribution.
   - Persist `place_id` indefinitely; never warehouse restricted Google Place details (ratings, hours, photos) or long-term route polylines in PostgreSQL/Redis beyond permitted terms.
5. **No Production Google Calls in Automated Tests (Rule R23):** Unit and CI tests use mocks/fixtures exclusively; live probes run only with explicit human approval and minimal call counts.

