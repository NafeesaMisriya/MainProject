# RouteWise — Multi-Device Physical Android Test Plan (Phase Z9)

Target backend: `https://routewise-backend-ct7w.onrender.com`
Target package: `com.routewise.routewise` (`1.0.0+1`)
Test hardware: **Phone A** and **Phone B** (two physical Android devices, Android 7.0 / API 24+).

> **Status Legend**
> - `[EXECUTED — BACKEND/AUTOMATED]`: Verified via automated unit/integration tests or live production API smoke tests.
> - `[PENDING — PHYSICAL DEVICES]`: Requires installation of the signed release APK on Phone A and Phone B.

---

## Pre-Conditions
1. Install the signed `app-release.apk` (from GitHub Releases) on both **Phone A** and **Phone B**.
2. Verify the APK SHA-256 matches the published release checksum.
3. Confirm both phones have internet connectivity and GPS/location enabled.
4. For Google Sign-In tests (Cases 7–10), confirm the **release keystore SHA-1** is registered in Firebase Console (`routewise-262db` → Android app `com.routewise.routewise`) and the updated `google-services.json` was bundled into the release APK.

---

## Test Cases

### 1. Fresh Installation & Onboarding `[PENDING — PHYSICAL DEVICES]`
- **Steps (Phone A):** Launch RouteWise for the first time.
- **Expected:** Privacy consent screen appears cleanly; accepting consent proceeds to the map without crash; no localhost/emulator errors.

### 2. Location Permission & GPS `[PENDING — PHYSICAL DEVICES]`
- **Steps (Phone A):**
  1. Deny location permission once → verify honest recovery state (no fabricated nearby places).
  2. Grant foreground location permission ("While using the app") → verify map centers on the phone's real GPS location and OpenFreeMap tiles + OSM attribution render.

### 3. Explore Mode & Nearby Recommendations `[PENDING — PHYSICAL DEVICES]`
- **Steps (Phone A):** Stay in Explore Mode (do not enter a destination).
- **Expected:** Proactive nearby recommendations load automatically (markers + cards); missing ratings/opening hours are shown honestly as unavailable (never fabricated).

### 4. Destination Search & Route Display `[PENDING — PHYSICAL DEVICES]`
- **Steps (Phone A):** Search for a destination (e.g., `Kochi` or `Munnar`), select an autocomplete result.
- **Expected:** Route polyline, destination marker, and route-aware recommendation cards render; Clear Destination asks for confirmation (Cancel preserves destination, Confirm returns to Explore Mode).

### 5. Intermediate Stops (Add, Complete, Skip) `[PENDING — PHYSICAL DEVICES]` `[BACKEND OWNERSHIP EXECUTED]`
- **Steps (Phone A):** During an active destination journey, add a recommended place as an intermediate stop, then complete or skip it.
- **Expected:** Original destination is never silently replaced (Destination Invariant); active target advances from the stop back to the original destination; "Open this leg in Google Maps" hand-off launches Google Maps without losing RouteWise journey state.

### 6. Two-Way Voice (STT, TTS, Stop Speaking) `[PENDING — PHYSICAL DEVICES]`
- **Steps (Phone A):** Tap the mic button, grant microphone permission, speak a request (e.g., `"find cafes nearby"` or `"tell me more about the first one"`).
- **Expected:** Visible transcript appears, recommendation feed refines, native Android TTS speaks the response, Stop-Speaking control stops playback immediately, backgrounding the app stops active STT/TTS cleanly.

### 7. Guest Mode & Guest-to-Google Account Migration `[PENDING — PHYSICAL DEVICES]` `[BACKEND SYNC EXECUTED]`
- **Steps (Phone A):**
  1. In Guest Mode, change preferences (e.g., select `cafe` + `viewpoint`, radius `5 km`) and save a place.
  2. Sign in with **Google Account 1** and confirm guest-to-account migration.
- **Expected:** Preferences and saved place are preserved under Google Account 1 with zero duplicates.

### 8. Google Sign-In & Account Identity `[PENDING — PHYSICAL DEVICES]`
- **Steps (Phone A):** Open Account/Profile screen after signing in with Google Account 1.
- **Expected:** Displays authenticated state, display name, and signed-in tier quotas (requires release SHA-1 registered in Firebase Console).

### 9. Cross-Device Synchronization (Same Account) `[PENDING — PHYSICAL DEVICES]` `[BACKEND SYNC EXECUTED]`
- **Steps (Phone A + Phone B):**
  1. Sign in with **Google Account 1** on **Phone B**.
  2. Verify Phone B receives the preferences and saved place created on Phone A.
  3. On Phone B, update preferences and save a second place; refresh on Phone A.
- **Expected:** Both devices converge on the latest server state stored in Neon PostgreSQL.

### 10. Account Isolation (Different Accounts) `[PENDING — PHYSICAL DEVICES]` `[BACKEND ISOLATION EXECUTED]`
- **Steps (Phone B):** Sign out of Google Account 1 and sign in with **Google Account 2** (or switch to Guest Mode).
- **Expected:** Phone B sees zero saved places, preferences, or journeys belonging to Google Account 1.

### 11. Account Export & Account Deletion `[PENDING — PHYSICAL DEVICES]` `[PRODUCTION API EXECUTED]`
- **Steps (Phone A, using a dedicated test Google account):**
  1. Tap **Export my data** → verify JSON shows preferences, saved places, consents, and `location_history_stored: false`.
  2. Tap **Delete my account and data** and confirm.
- **Expected:** All server-side user records (preferences, saved places, feedback, consents, journeys, stops) and local state are removed; signing back in starts with a clean slate.

### 12. Restart Persistence & Network Interruption Recovery `[PENDING — PHYSICAL DEVICES]`
- **Steps (Phone A):**
  1. Force-close RouteWise and reopen → verify preferences and saved places persist from Neon PostgreSQL.
  2. Toggle Airplane Mode on, trigger a search/refresh → verify graceful limited/error recovery state (no infinite spinner or crash).
  3. Re-enable network → verify normal operation resumes.

