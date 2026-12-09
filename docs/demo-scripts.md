# RouteWise Demonstration Scripts (Kerala — Zero-Cost Edition)

> **Zero-Fabrication Rule:** Do **not** hard-code coordinates from memory in scripts or code. Geocode all locations at runtime through `GET /api/v1/geocoding/search` (Geoapify free tier or `local_fixture` in zero-key mode).
>
> **Open-Data Honesty:** In Kothamangalam and along NH 85 toward Munnar, OpenStreetMap data frequently has sparse opening hours and no star ratings. RouteWise displays `"Rating unavailable"` and `"Hours unavailable"` honestly and scores missing fields neutrally (`0.5`).

---

## Prerequisites

1. Start the FastAPI backend (one command from `backend/`):
   ```powershell
   .\run_local.ps1
   ```
   - With free-tier `GEOAPIFY_API_KEY` and `ORS_API_KEY` in `backend/.env`, real OSM/Geoapify/OpenRouteService data is used.
   - Without keys, start with `PLACES_PROVIDER=local_fixture`, `ROUTING_PROVIDER=local_fixture`, `GEOCODING_PROVIDER=local_fixture` for offline/zero-key walkthroughs.
2. Verify `GET http://127.0.0.1:8000/api/v1/health` returns `status: "ok"`.
3. Geocode the demo starting point at runtime (do not hard-code coordinates):
   ```powershell
   Invoke-RestMethod "http://127.0.0.1:8000/api/v1/geocoding/search?q=Kothamangalam%2C%20Ernakulam%2C%20Kerala"
   ```
   Feed the returned `(longitude, latitude)` into the emulator via `adb emu geo fix <lng> <lat>`.
   *(Secondary richer-data area: geocode `"Central Kochi, Kerala, India"` in the same way.)*

---

## Demo A — Proactive Explore Mode (No Destination)

**Area:** Kothamangalam, Ernakulam, Kerala (and optionally Central Kochi for denser POIs).

1. **Launch & Onboarding:** Open RouteWise on Android. Complete onboarding with default or custom categories (e.g., Cafes, Restaurants, Fuel, Attractions).
2. **Proactive Discovery (AC-01, AC-02, AC-24):** Do **not** enter a destination or type a search. Once the foreground location fix arrives, verify:
   - MapLibre + OpenFreeMap tiles center on the current location with visible attribution (`© OpenFreeMap · © OpenMapTiles · © OpenStreetMap contributors`).
   - Recommendation markers and `"Explore nearby"` cards appear automatically.
   - Missing ratings/hours show `"Rating unavailable"` / `"Hours unavailable"` (AC-Z2).
3. **Movement Refresh (AC-05):** Move the simulated location by > 250 m (after cooldown) and verify the feed refreshes without flickering or clearing existing cards during loading.
4. **Focused Refinement & Return (AC-07, AC-09, AC-10):**
   - Tap `Cafes` chip → feed refines to cafes.
   - Tap `Show more` → additional non-duplicate places load.
   - Tap `All nearby` → general proactive feed is restored.
5. **Direct Navigation:** Tap `Details` on a place → inspect `"Why this place?"` and score breakdown → tap `Navigate there` → advisory guidance starts for that place.

---

## Demo B — Destination Mode & Intermediate Stop (Rule 5 Invariant)

**Routes:**
- Route B1: `Kothamangalam` → `Kochi`
- Route B2: `Kothamangalam` → `Munnar` (along NH 85)

1. **Search & Select Destination (AC-03):** Tap `"Where to? (Optional — Explore active)"` and type `"Munnar"` (or `"Kochi"`). Wait for debounced autocomplete results from `/api/v1/geocoding/search` and select the result.
2. **Route & Corridor Recommendations:** Verify:
   - Teal route polyline and red final-destination marker render on MapLibre.
   - Top `JourneyGuidanceBanner` shows `"To: Munnar"`, `"Advisory"` badge, and route distance/duration.
   - Bottom panel switches to `"Along your route"` and displays detour previews (`+X min · +Y km detour`).
3. **Add Intermediate Stop (AC-11, Rule 5):**
   - Tap `Details` on a corridor recommendation along NH 85 → tap `"Add as stop"`.
   - Verify the banner updates to `"Next stop: <Place>"` AND explicitly preserves `"Final destination: Munnar"`.
   - Verify a purple intermediate-stop pin appears and the polyline routes through the stop to Munnar.
4. **Complete Stop & Continue (AC-12):**
   - Tap the checkmark (`Done`) on the intermediate stop chip.
   - Verify the active leg returns to `"To: Munnar"` and the original destination was never lost.
5. **Optional Google Maps Hand-off (Rule 11):**
   - Tap `"Open leg in Google Maps"` → launches the Android navigation intent for ONLY the active leg while RouteWise keeps the trip state.
6. **Clear Destination Confirmation (AC-13, Rule 5):**
   - Tap `×` → `"Clear destination?"` dialog appears.
   - Tap `"Keep destination"` → route stays active.
   - Tap `×` again → tap `"Clear destination"` → returns cleanly to `"Explore nearby"`.

---

## Demo C — Two-Way Voice & Ambiguity Handling

1. **Push-to-Talk Activation (AC-06, AC-20):** Tap the Mic FAB (`voice_mic_fab`). Note that RouteWise never listens continuously in the background.
2. **Voice Category Query:** Speak (or type in the sheet fallback) `"Find cafes"` → verify visible transcript, spoken TTS reply, and the recommendation panel refines via the exact same service as touch.
3. **Explain & Repeat (AC-08):** Ask `"Tell me about the second one"` → assistant resolves index 1 and explains why it was recommended (honestly stating `"Rating unavailable"` if missing). Ask `"Repeat"` → repeats the last reply.
4. **Ambiguous Reference Clarification (AC-17):** With multiple places shown and no active reference, say `"Add that one as a stop"` → assistant asks `"Which place would you like? First is ..., second is ..."` and executes **no** action. Reply `"the second one"` → adds the second place as an intermediate stop without changing the original destination.
5. **Stop Speaking & Voice Off (AC-16, AC-19):** Tap `"Stop speaking"` while TTS is active → speech stops immediately. In Settings, toggle `Voice alerts` off → confirm no TTS speech is triggered on subsequent replies.
