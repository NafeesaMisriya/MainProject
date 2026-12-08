# RouteWise Demo Scripts (Zero-Cost Edition)

> **Rule:** Never hard-code place coordinates in scripts, code, or configuration. Always resolve demo locations dynamically at runtime through the configured `GeocodingProvider` (Geoapify by default), and keep all API keys exclusively in `backend/.env` (never printed or committed).

## Prerequisites

1. Obtain free, card-free API keys:
   - **Geoapify** (Places + Geocoding): sign up at `https://www.geoapify.com/` (3,000 credits/day, no card required).
   - **OpenRouteService** (Routing + steps): sign up at `https://openrouteservice.org/` (~2,000 directions/day, no card required).
2. Put both keys into `backend/.env` (copied from `backend/.env.example`).
3. Start the backend with one command:
   ```powershell
   cd backend
   .\run_local.ps1
   ```
4. Verify `/api/v1/health` returns `"status": "ok"` and `"api_key_configured": true` for Geoapify and ORS.
5. For physical Android device testing over USB:
   ```powershell
   adb reverse tcp:8000 tcp:8000
   ```
6. Note for debug testing: debug builds may send the `X-RouteWise-Debug-Quota-Override: true` header (only honored when `APP_ENV=development` and `ALLOW_DEBUG_QUOTA_OVERRIDE=true`) to exceed per-user daily quotas during repeated demo runs.

---

## Demo A — Explore Mode (No Destination)

**Primary demo area:** `Kothamangalam, Ernakulam, Kerala, India`  
**Secondary test area (richer POI density):** `Central Kochi, Kerala, India`

### What to Expect with Open Data (AC-Z2)
- In smaller towns like **Kothamangalam**, OpenStreetMap / Geoapify POI records frequently lack `opening_hours`, `website`, `phone`, and always lack Google-style star ratings and photos.
- RouteWise must display missing fields honestly as `"Unavailable"` (never inventing ratings or hours) and score missing attributes **neutrally** (`0.5`), leaning on preference category match, distance, time context, and user feedback.
- Switching the test/simulated location to **Central Kochi** demonstrates higher POI density under the exact same engine.

### Script Steps
1. **Launch & Onboarding:** Open RouteWise on Android, accept location explanation, grant foreground location permission, select default or custom categories (e.g., `cafe`, `restaurant`, `fuel`, `pharmacy`, `tourist_attraction`), and continue.
2. **Dynamic Location Resolution (for Mock-Location / Emulator Demo):**
   - Resolve `"Kothamangalam, Ernakulam, Kerala, India"` via `GeocodingProvider` (never hard-code coordinates) and feed the resulting coordinates into the Android mock-location provider or dev debug panel.
3. **Proactive Feed (Zero User Input):**
   - Verify no destination is entered.
   - Confirm map markers and recommendation cards appear automatically around Kothamangalam, with visible OpenFreeMap / OpenMapTiles / OpenStreetMap attribution in the map corner (`AC-Z4`).
4. **Honest Open-Data Display (`AC-Z2`):**
   - Open a card whose OSM record has no rating or opening hours; confirm `"Unavailable"` is shown and `"Why this?"` chips reflect only real inputs (e.g., category match + straight-line distance).
5. **Movement Refresh:**
   - Move mock location by >= 250 m (after cooldown) or simulate moving into **Central Kochi, Kerala, India** (geocoded dynamically); verify cards refresh smoothly without flicker.
6. **Direct Navigation:**
   - Select a recommendation and start direct navigation (Explore -> DirectNav); verify advisory guidance banner appears and stops cleanly on arrival/end.

---

## Demo B — Destination Mode & Intermediate Stop

**Demo Route 1 (Urban / Peri-urban Corridor):**  
- Origin: Geocode `"Kothamangalam, Ernakulam, Kerala, India"`  
- Destination: Geocode `"Kochi, Kerala, India"`

**Demo Route 2 (Scenic Highway Corridor along NH 85):**  
- Origin: Geocode `"Kothamangalam, Ernakulam, Kerala, India"`  
- Destination: Geocode `"Munnar, Idukki, Kerala, India"` (corridor follows NH 85; good for fuel, cafe, scenic/viewpoint, and rest-area recommendations)

### Script Steps
1. **Enter Destination:** Type `"Munnar"` (or `"Kochi"`) in the destination search box (debounced >= 500 ms, >= 3 chars). Select the geocoded candidate returned by `GeocodingProvider`.
2. **Route & Corridor Recommendations:**
   - Verify RouteWise computes the route via `RoutingProvider` (OpenRouteService), renders the polyline, displays route attribution (`© openrouteservice by HeiGIT | Data © OpenStreetMap contributors`), and automatically fetches corridor recommendations along the route.
   - Inspect a recommendation's detour preview (`+X min, +Y km`).
3. **Add Intermediate Stop (Destination Invariant — Rule 5):**
   - Select a recommended stop (e.g., a cafe or fuel station along NH 85) and choose **Add as stop**.
   - Verify `original_destination` remains **Munnar** (never overwritten), `active_target` becomes the intermediate stop, and the route updates to `current_location -> stop -> Munnar`.
4. **Reroute Failure Resilience:**
   - Simulate a routing provider failure/offline state while attempting a route update; verify the last valid route remains intact (`AC-15`).
5. **Complete Stop & Continue:**
   - Simulate arrival (distance + dwell) at the intermediate stop, mark it completed, and verify RouteWise transitions `active_target` back to **Munnar** and continues the journey.
6. **Explicit Clear:**
   - Explicitly clear the destination (with confirmation) and verify RouteWise returns cleanly to **Explore Mode** around the current location (`AC-13`).

