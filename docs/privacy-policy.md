# RouteWise Privacy Policy (Draft Checklist for Legal Review — Not Legal Advice)

**Policy Version:** `2026-01`

> **Notice:** This document is a structured engineering privacy checklist drafted for legal review before any public release. It does not constitute legal advice.

## 1. Data We Collect & Minimise
- **Foreground Location (Ephemeral Only):** Used solely while RouteWise is in the foreground to discover nearby places and compute advisory routes. **No background location is requested, and no location history is stored.** Backend logs redact coordinates beyond 2 decimal places.
- **Preferences & Saved Places:** Category preferences, search radius, dietary/accessibility flags, voice alert settings, saved places, and dismissed places.
- **Account Identifier (Optional):**
  - **Guest Mode:** Local-only preferences on device with tighter daily API quotas.
  - **Signed-In Mode (Firebase Spark — Google Sign-In only; no phone OTP):** Firebase UID and display name used to sync preferences and saved places across devices.
- **Voice Input:** Push-to-talk only (never always-listening). Processed via Android's native `SpeechRecognizer` and `TextToSpeech` with no RouteWise cloud audio storage.

## 2. Third-Party Services & Attribution
- **OpenFreeMap / OpenMapTiles / OpenStreetMap (ODbL):** Vector map tiles.
- **Geoapify (Free Tier):** Place discovery and geocoding.
- **OpenRouteService (Free Tier):** Advisory route geometry and maneuver steps.
- **Firebase Authentication (Spark Plan):** Optional Google Sign-In authentication.

## 3. User Data Rights (In-App Controls)
- **Consent (`POST /api/v1/consent`):** Users can review and accept the active policy version in-app.
- **Data Export (`GET /api/v1/account/export`):** Users can export their stored preferences, consent records, saved places, and summary counts as JSON at any time (confirming `location_history_stored: false`).
- **Delete Account & Data (`DELETE /api/v1/account/me`):** Users can permanently delete their account and all cascaded backend and local data from Settings with explicit confirmation.

