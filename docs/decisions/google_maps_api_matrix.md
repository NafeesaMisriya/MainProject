# RouteWise v2 — Google Maps Platform API Capability, Field-Mask & SKU Matrix

**Document ID:** `google_maps_api_matrix`  
**Phase / Task:** Phase 1 — Task 1.2  
**Date Verified Against Google Docs:** `2026-12-23`  
**Status:** Verified against published 2025–2026 Google Maps Platform documentation; live Kerala behaviour & Demo Key endpoint coverage marked `[UNVERIFIED]` until Task 1.3 live probe passes.

---

## 1. Core Billing & Field-Mask Rules (Verified `2026-12-23`)

1. **Highest-SKU Rule (`X-Goog-FieldMask`):** Every **Places API (New)** and **Routes API** request MUST specify an explicit `X-Goog-FieldMask` header — **wildcard `*` is strictly forbidden**. Including even a single Enterprise field bills the entire call at the Enterprise SKU tier.
2. **Per-SKU Monthly Free Thresholds (Non-Pooling, Reset Monthly):**
   - **India-eligible billing accounts:** `70,000` Essentials / `35,000` Pro / `7,000` Enterprise billable events per SKU per month.
   - **Global standard billing accounts:** `10,000` Essentials / `5,000` Pro / `1,000` Enterprise billable events per SKU per month.
   - **Google Maps Demo Key (Prototyping Only — No Billing Account):** Hard-capped at **`100` requests/day per supported API** (`0` billing risk; automatically pauses at 100/day).
3. **Routes Matrix Element Multiplication:** `computeRouteMatrix` bills **per element** ($\text{origins} \times \text{destinations}$), NOT per HTTP request! For example, `1 origin × 12 candidates = 12 elements` and `12 candidates × 1 destination = 12 elements` (`24` billable elements per full detour batch).

---

## 2. Complete Operation-to-SKU Matrix

| Operation | Official Google API & Endpoint | Named Field-Mask Profile | Expected SKU Tier | Billable Event Unit | India Free / Mo (Global) | Demo Key Support | Proposed Dev Daily Cap *(Needs Approval)* |
|---|---|---|---|---|---:|---|---|
| **Display Interactive Map** | **Maps SDK for Android** (`google_maps_flutter`) | N/A (native SDK) | **Essentials** | Per map load / SDK initialization | `70,000` (`10,000`) | `[UNVERIFIED]` *(Demo Key primarily targets web/API prototyping; test in Phase 3)* | `500` loads/day |
| **Destination Autocomplete** | **Places API (New)**<br>`POST places.googleapis.com/v1/places:autocomplete` | `AUTOCOMPLETE_SESSION` (`suggestions.placePrediction.placeId,text,structuredFormat`) | **Essentials** *(with session token)* `[VERIFY in console]` | Per session / request | `70,000` (`10,000`) | `[UNVERIFIED]` (<= 100/day if enabled) | `300` req/day |
| **Explore Nearby Discovery** | **Places API (New)**<br>`POST places.googleapis.com/v1/places:searchNearby` | `DISCOVERY_MINIMAL` | **Pro** *(note: `location` triggers Pro on Search endpoints)* | Per request (up to 20 places) | `35,000` (`5,000`) | **Supported** (`<= 100`/day) | `200` req/day |
| **Route-Aware Discovery** | **Places API (New)**<br>`POST places.googleapis.com/v1/places:searchText` *(with `searchAlongRouteParameters`)* | `DISCOVERY_WITH_ROUTING` | **Pro** *(verify whether `routingSummaries` stays Pro or triggers Enterprise `[VERIFY live]`)* | Per request | `35,000` (`5,000`) | `[UNVERIFIED]` (`searchText` supported; verify `searchAlongRouteParameters`) | `200` req/day |
| **Place Details (Basic)** | **Places API (New)**<br>`GET places.googleapis.com/v1/places/{placeId}` | `PLACE_DETAILS_BASIC` | **Pro** (`displayName`, `primaryType`) | Per request | `35,000` (`5,000`) | **Supported** (`<= 100`/day) | `200` req/day |
| **Place Details (Rich / Enriched)** | **Places API (New)**<br>`GET places.googleapis.com/v1/places/{placeId}` | `PLACE_DETAILS_ENRICHED` (`rating`, `userRatingCount`, `priceLevel`, `regularOpeningHours`, `servesVegetarianFood`, `accessibilityOptions`) | **Enterprise** *(or Enterprise + Atmosphere for `servesVegetarianFood` `[VERIFY live]`)* | Per request | `7,000` (`1,000`) | `[UNVERIFIED]` (<= 100/day) | `80` req/day *(strictly guarded!)* |
| **Route Calculation (Standard)** | **Routes API**<br>`POST routes.googleapis.com/directions/v2:computeRoutes` (`routingPreference=TRAFFIC_UNAWARE`, `<= 10` intermediates) | `ROUTES_STANDARD` | **Essentials** | Per request | `70,000` (`10,000`) | **Supported** (`<= 100`/day) | `300` req/day |
| **Route Calculation (Live Traffic)** | **Routes API**<br>`POST routes.googleapis.com/directions/v2:computeRoutes` (`routingPreference=TRAFFIC_AWARE`) | `ROUTES_TRAFFIC` | **Pro** | Per request | `35,000` (`5,000`) | `[UNVERIFIED]` (`computeRoutes` supported; verify `TRAFFIC_AWARE`) | `200` req/day |
| **Route Matrix (Detours & Stop Insertion)** | **Routes API**<br>`POST routes.googleapis.com/distanceMatrix/v2:computeRouteMatrix` | `ROUTES_MATRIX_BASIC` (`originIndex,destinationIndex,duration,distanceMeters,status,condition`) | **Essentials** (`TRAFFIC_UNAWARE`) / **Pro** (`TRAFFIC_AWARE`) | **Per element (`origins × destinations`)** | `70,000` / `35,000` (`10,000` / `5,000`) | `[UNVERIFIED]` *(Demo Key docs list `computeRoutes`; fallback to bounded `computeRoutes` if matrix unsupported)* | `500` elements/day *(dev)* |
| **Native Turn-by-Turn Navigation** | **Navigation SDK for Android** (`google_navigation_flutter` / Kotlin) | N/A (Mobility SKU) | **Separate Mobility SKU** `[APPROVAL REQUIRED]` | Per trip / active device `[VERIFY]` | Separate terms | **NOT Supported** | **DISABLED** until Task 1.4 POC |

---

## 3. Exact Named `X-Goog-FieldMask` Profiles (`routewise_v2/backend/app/providers/google_maps/field_masks.py`)

No provider code may construct ad-hoc field masks or send `*`. Every request must reference one of these named constants:

### 3.1 `DISCOVERY_MINIMAL` (Places `searchNearby` / `searchText` — Target: **Pro SKU**)
```text
places.id,places.displayName,places.location,places.primaryType,places.types,places.formattedAddress,places.businessStatus
```
- **Why:** Zero Enterprise fields (`rating`, `priceLevel`, `regularOpeningHours` intentionally excluded from bulk discovery to protect Enterprise quota). Returns everything needed for Stage 1–3 spatial/category filtering, `unmapped` handling (`ALG-3`), and map pins.

### 3.2 `DISCOVERY_WITH_ROUTING` (Places `searchText` + `searchAlongRouteParameters` — Target: **Pro SKU `[VERIFY live]`**)
```text
places.id,places.displayName,places.location,places.primaryType,places.types,places.formattedAddress,places.businessStatus,routingSummaries
```
- **Why:** Adds Google's route-origin travel summary without triggering Enterprise Place Data fields. If Task 1.3 live probe shows `routingSummaries` incurs a higher SKU than expected, fall back automatically to `DISCOVERY_MINIMAL` + `computeRouteMatrix`.

### 3.3 `PLACE_DETAILS_BASIC` (Places `GET /v1/places/{placeId}` — Target: **Pro SKU**)
```text
id,displayName,formattedAddress,location,primaryType,types,businessStatus
```
- **Why:** Safe fallback detail profile when the Enterprise daily/monthly budget is exhausted (`limited_mode=false`, missing ratings/hours remain `None` per Rule R9).

### 3.4 `PLACE_DETAILS_ENRICHED` (Places `GET /v1/places/{placeId}` — Target: **Enterprise SKU**)
```text
id,displayName,formattedAddress,location,primaryType,types,businessStatus,rating,userRatingCount,priceLevel,regularOpeningHours,currentOpeningHours
```
- **Optional Atmosphere Fields (`[VERIFY SKU before adding]`):** `servesVegetarianFood`, `accessibilityOptions`, `restroom` may map to **Enterprise + Atmosphere** (a separate SKU with its own cap!). Keep them **excluded** from `PLACE_DETAILS_ENRICHED` until Task 1.3 verifies their exact SKU billing line in Google Cloud Console.
- **Usage Policy:** Called ONLY when (a) a user opens a place detail card, OR (b) enriching the final shortlisted Top-3 candidates before a proactive recommendation announcement — **never** on all 20–150 raw discovery candidates!

### 3.5 Routes API Field Masks
- **`ROUTES_STANDARD` / `ROUTES_TRAFFIC`:**
  ```text
  routes.duration,routes.staticDuration,routes.distanceMeters,routes.polyline.encodedPolyline,routes.legs.distanceMeters,routes.legs.duration,routes.legs.steps.navigationInstruction,routes.legs.steps.distanceMeters,routes.legs.steps.staticDuration,routes.legs.steps.startLocation,routes.legs.steps.endLocation
  ```
- **`ROUTES_MATRIX_BASIC`:**
  ```text
  originIndex,destinationIndex,duration,distanceMeters,status,condition
  ```

---

## 4. Prototyping With Google Maps Demo Key vs Full Billing Keys

| Aspect | Phase 2–13 Development With **Maps Demo Key** | Switching to **Standard Billing Keys** (Once Functional) |
|---|---|---|
| **Daily Hard Cap** | `100` req/day per supported API (Google-enforced, **\$0 guaranteed**) | India monthly free caps (`70k / 35k / 7k`) + Google Cloud Console daily quotas + PostgreSQL `provider_usage_ledger` |
| **Backend Key Placement** | Untracked `routewise_v2/backend/.env` (`GOOGLE_MAPS_BACKEND_API_KEY`) — **never paste in chat or commit** | Swap `.env` / Render env var only — **zero code changes needed!** |
| **Android Maps Key Placement** | Untracked `routewise_v2/mobile/android/local.properties` (`GOOGLE_MAPS_ANDROID_API_KEY`) | Swap `local.properties` with package+SHA-1 restricted Maps SDK key — **zero code changes needed!** |
| **Fallback When Demo Cap Hit or Endpoint Unsupported** | If `computeRouteMatrix` is unavailable on Demo Key, adapter falls back cleanly to bounded `computeRoutes` (`M <= 3`); if 100/day cap is reached, returns clean `limited_mode=true` | Full `computeRouteMatrix` (`M <= 12` elements) + full Android Maps SDK + optional Task 1.4 Navigation SDK POC |

---

## 5. Google Maps Platform Terms of Service Storage Classification (Rule R22)

| Field / Artifact | Persistent DB Storage Permitted? | RouteWise v2 Handling |
|---|---|---|
| `place_id` (Google Place ID) | **YES (indefinite)** | Stored in `saved_places`, `recommendation_feedback`, `recommendation_events`, `place_suppressions`, `journey_stops` |
| `latitude` / `longitude` | **Temporary only (`<= 30 days`)** | Kept ephemeral in memory / active session; purged/refreshed on demand — never built into a permanent POI warehouse |
| `rating`, `userRatingCount`, `priceLevel`, `openingHours`, `displayName`, `encodedPolyline` | **NO long-term storage / warehousing** | Ephemeral request/session scope only; re-fetched via `place_id` or `computeRoutes` when needed |
| User-generated data (`user_interests`, `user_activities`, `consent_records`, `user_note`) | **YES (user-owned)** | Stored in Neon PostgreSQL under `DEC-08` retention (`0-day` raw imports, `180-day` derived signals) |
