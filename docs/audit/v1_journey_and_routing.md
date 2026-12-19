# RouteWise v1 Audit — Journey, Routing & Detour Mechanics

**Task:** Phase 0 — Task 0.1 (Read-Only v1 Audit)  
**Sources Verified:**
- [route_service.py](file:///C:/Users/Admin/Desktop/MainPro/MainProject/backend/app/services/route_service.py)
- [journey_service.py](file:///C:/Users/Admin/Desktop/MainPro/MainProject/backend/app/services/journey_service.py)
- [ors_routing.py](file:///C:/Users/Admin/Desktop/MainPro/MainProject/backend/app/services/providers/ors_routing.py)
- [geoapify_routing.py](file:///C:/Users/Admin/Desktop/MainPro/MainProject/backend/app/services/providers/geoapify_routing.py)
- [journey_provider.dart](file:///C:/Users/Admin/Desktop/MainPro/MainProject/mobile/lib/features/journey/providers/journey_provider.dart)

---

## 1. v1 Routing & Alternatives (`[EXISTING-V1]`)

- **Providers:** Primary = HeiGIT OpenRouteService (`https://api.heigit.org/openrouteservice/v2/directions/driving-car/geojson`); fallback = Geoapify Routing (`/v1/routing`).
- **Known Limitations of v1 Routing Stack:**
  - ORS restricts `alternative_routes` to straight-line distances `< 95 km` (`ORS_MAX_ALTERNATIVES_DISTANCE_METERS = 95_000.0`).
  - Neither ORS nor Geoapify provides live traffic congestion or traffic-aware travel times.
  - Easiest-route heuristic computes `maneuvers / max(km, 0.5) + 5.0 * unpaved_fraction` from ORS `extra_info.surface`.
- **Caching:** Geohash precision-6 key `route:{o_gh}:{mid_gh}:{d_gh}:{opt_sig}` in in-memory `TTLCache` (wiped on Render restart).

---

## 2. v1 Corridor Discovery & Detour Calculation (`route_service.py`)

1. **Client-Geometry Synthetic Duration Defect (`L449–L465`):** When Flutter sends `route_geometry` to avoid re-fetching the route, `discover_along_route()` fabricates `base_route.duration_seconds = round(total_m / 11.1, 1)` ($\approx 40\text{ km/h}$), which distorts `extra_sec = via_route.duration_seconds - base_route.duration_seconds`!
2. **Polyline Projection & Chainage (`L72–L215`):** `project_point_onto_polyline()` uses local equirectangular tangent-plane projection per segment, accurately supporting sparse straight segments and curves. `is_place_ahead_on_route()` checks `place_chainage >= user_chainage - 150.0 m`.
3. **Corridor Sampling (`L492–L540`):** Queries `origin` at full `preferred_radius_m` (`limit=30`) + up to 3 evenly spaced points on the forward lookahead polyline at `min(preferred_radius_m, 2000 m)` (`limit=20`).
4. **Top-$K$ Detours (`L572–L590`):** Sorts corridor-filtered candidates by straight-line perpendicular distance `corridor_distances` and computes road insertion detours via **individual `compute_cached_route()` calls for only the top $K = 3$**. Candidates ranked 4+ receive `detour_minutes = None`.

---

## 3. v1 Journey & Stopover State Machine (`journey_service.py` & `journey_provider.dart`)

- **Destination Invariant:** `Journey` persists `original_destination_*` separately from `active_target_*` and ordered `JourneyStop` rows (`MAX_PENDING_STOPS = 5`). `_recompute_active_target()` promotes the first `pending|active` stop to `active`, reverting to `original_destination` once all stops are completed/skipped.
- **Ownership & Cascade:** `Journey.user_id` is bound to the verified caller principal on creation; cross-user reads/mutations raise `LookupError` (`404`); account deletion cascades to `journeys` and `journey_stops`.
- **Preview vs Active Separation (Mobile):** `DestinationState.plannedStops` holds preview stopovers without calling `startJourney()`, and `startJourney()` preserves `initialRoute` when it has usable geometry.
- **Verified v1 Defects to Fix in v2:**
  1. **Non-Transactional Stop Mutation:** `add_stop()`, `update_stop_status()`, and `remove_stop()` append/modify `JourneyStop` rows and call `session.commit()` even when `_compute_journey_route()` fails (preserving `last_valid` route polyline, which now disagrees with the mutated stop list!). v2 MUST compute the full route first and swap transactionally only on success.
  2. **Append-Only Stop Insertion:** v1 always appends new stops at `max(sequence) + 1` instead of cheapest-insertion positioning (`Eq. 12.1`).
  3. **No Process-Death Hydration:** If Android kills the backgrounded Flutter app mid-drive, `JourneyNotifier` does not automatically reload the active journey from `GET /api/v1/journeys/{id}`.
  4. **Google Maps Platform Transition:** v2 replaces ORS/Geoapify routing with **Google Routes API (`computeRoutes` + `computeRouteMatrix`)** and **Google Places API (New) Search Along Route**, strictly accounting for matrix elements and ToS storage rules.

