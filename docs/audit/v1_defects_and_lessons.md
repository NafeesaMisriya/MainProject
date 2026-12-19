# RouteWise v1 Audit — Verified Defects, Risks & Lessons for v2

**Task:** Phase 0 — Task 0.1 (Read-Only v1 Audit)  
**Audited Commit:** `main` @ `560413d`

---

## 1. Verified Pre-Existing Defects in v1

| # | Defect | Exact Location | Why It Matters for v2 |
|---:|---|---|---|
| **D1** | **Unconfirmed Voice Journey Mutations (Violates R12)** | `mobile/lib/features/voice/providers/voice_provider.dart` L1195, L1224, L1238, L1335 | `addStopOrNavigate`, `skipStop`, `completeStop`, and `clearDestination` mutate active journeys without asking confirmation. v2 MUST enforce expiring `PendingConfirmation` before any consequential action. |
| **D2** | **Non-Transactional Stop Mutation on Reroute Failure** | `backend/app/services/journey_service.py` L348–L370, L397–L411, L438–L452 | Commits `JourneyStop` inserts/edits to DB before knowing whether `_compute_journey_route()` succeeded, leaving DB stops out of sync with `last_valid` route polyline. v2 MUST compute full route first and swap transactionally. |
| **D3** | **Synthetic Duration (`distance / 11.1`) Distorting Detours** | `backend/app/services/route_service.py` L461 | When Flutter passes `route_geometry`, backend invents `base_route.duration_seconds` at a fixed 40 km/h speed and subtracts it from real `via_route.duration_seconds`. v2 MUST use real Google Routes API / Matrix durations only (Rule R9). |
| **D4** | **Feedback Affinity Un-Decayed, Un-Capped & Baked Into Base Score** | `backend/app/api/v1/recommendations.py` L79–L87; `recommendation_engine.py` L359–L373 | No decay, no dedupe, no cap, and cannot disable personalisation cleanly. Fixed by v2 `ALG-1` (6-factor travel-only `B`, both `α` and `βπ` disabled when personalisation is off). |
| **D5** | **`_dietary_and_budget_bonus` Ignores `dietary_tags` & Overflows Weight Sum** | `backend/app/services/recommendation_engine.py` L197–L218 | Checks only `name` and `categories` (omitting `place.dietary_tags`), and adds up to `+0.18` outside the 1.0 weight sum. Fixed in v2 by keeping strict diet in Stage 3 and soft diet cleanly inside normalised `P`. |
| **D6** | **`bayesian_rating_score` Mis-handles `votes = None` & Uses `/5` Scaling** | `backend/app/services/recommendation_engine.py` L47–L53 | Treats missing `review_count` as `0`, returning `3.8 / 5 = 0.76` instead of neutral `0.50`! v2 requires BOTH `rating` and `votes` to compute `Q = (r̃ - 1)/4`, else `Q_UNKNOWN = 0.50` (`ALG-2`). |
| **D7** | **`max_detour_minutes` & `open_now == False` Not Hard-Filtered** | `backend/app/services/recommendation_engine.py` L475, L501 | Closed places and excessive-detour places remain eligible with lower scores instead of being rejected in Stage 3. |
| **D8** | **In-Memory Quota Guard & Unused `usage_counters` Table** | `backend/app/core/budget.py`; `backend/app/models/usage.py` | Render container restarts reset all counters to zero — unacceptable for a **billing-linked Google Maps Platform account**! v2 MUST persist SKU & matrix-element usage in PostgreSQL. |
| **D9** | **Voice Confidence Docstring vs Code Mismatch (`0.5` vs `0.35`)** | `mobile/lib/features/voice/providers/voice_provider.dart` L866 vs L896 | Comment claims `< 0.5`, actual check is `< 0.35`. |
| **D10** | **Continuous Hands-Free Loop Colliding With TTS & OEM STT** | `mobile/lib/features/voice/providers/voice_provider.dart` L44; `MainActivity.kt` | Default always-on `SpeechRecognizer` loop caused OPPO/ColorOS `0.0f` confidence rejections, timeout loops, and blocked proactive TTS announcements. |
| **D11** | **Formatting Drift (`ruff format --check .` Fails on 74 Files)** | `backend/` | v1 only ran `ruff check`, never `ruff format --check`. v2 CI will enforce both from Phase 2. |

---

## 2. Critical Technical Risks & Prerequisites for Google Maps Platform v2

1. **Google Maps Platform Billing Risk (Highest Priority — Rules R19, R20):**
   - Creating a Google Cloud billing account enables pay-as-you-go charges from call #1 past per-SKU monthly free thresholds.
   - **Budget alerts are NOT spending caps.** Phase 1 MUST verify the current India pricing sheet (published thresholds cited in plan: `70,000` Essentials / `35,000` Pro / `7,000` Enterprise — verify exact date & eligibility in Google Cloud Console during Task 1.1–1.2!), configure hard daily/per-minute quotas in Google Cloud Console, separate Android vs Server API keys, enforce minimal named `X-Goog-FieldMask` profiles, and persist SKU/element counts in PostgreSQL.
2. **Google Maps Platform ToS Content Storage Risk (Rules R21, R22):**
   - Never display Google Places/Routes outputs on a non-Google map.
   - Store `place_id` indefinitely, keep any temporary `lat/lng` strictly within permitted limits, and never warehouse restricted Google Place details (ratings, hours, photos, polylines) into a permanent local DB.
3. **Navigation SDK Uncertainty (Phase 1.4 Gate):**
   - Google Navigation SDK for Android has separate licensing/billing SKUs and native Android Activity/Fragment lifecycle complexity with Flutter. Keep it disabled until the isolated Task 1.4 POC proves feasibility and billing terms.
4. **Algorithm Specification Cross-Check (Consistency Check for Task 0.2):**
   - [ROUTEWISE_ALGORITHMS_AND_EQUATIONS.md](file:///C:/Users/Admin/Desktop/MainPro/MainProject/docs/architecture/ROUTEWISE_ALGORITHMS_AND_EQUATIONS.md) already aligns with the Google Maps Platform Edition plan on `ALG-1`–`ALG-5` (6-factor travel-only `B`, no `F` in `B`, `Q_UNKNOWN = 0.50`, unmapped named POIs retained, personalisation-off `α = 0 & β_eff = 0 => S = B`, null-safe sort, mode-aware `κ`, `n = 1` guard, no auto-mutation).
   - **Minor gap flagged for Task 0.2:** The new plan's Task 8.6 adds explicit category strategies for **Shopping** and **Entertainment** (in addition to Restaurant, Tourist Attraction, Nature, Fuel Station, Rest Stop) — we will add their explicit starting strategy weight rows when updating `ROUTEWISE_ALGORITHMS_AND_EQUATIONS.md` in Task 0.2.
5. **Windows Development Environment Prerequisite (Task 0.3):**
   - Flutter SDK is installed at `C:\Users\Admin\Downloads\flutter_windows_3.50.2-stable\flutter\bin` (not in default system PATH inside the workspace sandbox) and Python 3.13 venv is in `backend\.venv`. Ensure v2 PowerShell scripts/docs reference explicit paths or add Flutter to User `PATH`.

