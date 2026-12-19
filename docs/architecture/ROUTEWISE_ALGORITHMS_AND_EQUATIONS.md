# RouteWise — Canonical Algorithm and Decision Logic Specification

**Document ID:** `ROUTEWISE_ALGORITHMS_AND_EQUATIONS`  
**Phase / Task:** Phase 0 — Task 0.1 (Resolved Canonical Specification — Documentation-Only)  
**Date:** 2026-12-19  
**Primary References:**
1. `ROUTEWISE_AGENT_IMPLEMENTATION_PLAN.md` (target product & system requirements)
2. *RouteWise: POI Discovery, Ranking and Selection Algorithms* PDF (detailed v2 mathematical proposal — **cross-checked & corrected in Part F; NOT proof of v1 implementation**)
3. [v1_architecture.md](file:///C:/Users/Admin/Desktop/MainPro/MainProject/docs/audit/v1_architecture.md), [v1_recommendation_formula.md](file:///C:/Users/Admin/Desktop/MainPro/MainProject/docs/audit/v1_recommendation_formula.md), and audited v1 source code (`main` @ `560413d`, read-only)
4. [google_cloud_setup.md](file:///C:/Users/Admin/Desktop/MainPro/MainProject/docs/decisions/google_cloud_setup.md) (Google Maps Platform setup & cost governance)

---

## Status Label Legend & Epistemic Rules

Every algorithm, equation, and numeric parameter in this specification carries one of three explicit status labels:

| Label | Meaning |
|---|---|
| **`VERIFIED V1 IMPLEMENTATION`** | Confirmed line-by-line in the existing RouteWise v1 repository (`backend/` or `mobile/`). Reference behaviour only. |
| **`REQUIRED V2 DESIGN`** | Resolved architectural & algorithmic design for the clean `routewise_v2/` rebuild. **Not yet implemented.** |
| **`PROPOSED / NOT YET APPROVED`** | Experimental starting weight, threshold, decay constant, or optional feature that requires offline calibration (Task 4.10) or live provider verification before being locked as final. |

> **Strict Calibration & Implementation Notice:** No v2 algorithm in this document is implemented yet. Every numeric weight, threshold, and decay constant is an **experimental starting value** stored in versioned configuration and calibrated via the offline evaluation harness (Part C.3). Hard eligibility constraints (Stage 3) remain strictly separate from scoring and personalisation (Invariant `I-1` / Rule R10).

---

## Summary of Resolved Algorithm Decisions (`ALG-1` to `ALG-5`)

All open mathematical and design conflicts from the initial audit have been resolved as follows for `routewise_v2/`:

| Decision ID | Topic | Resolved v2 Design (`REQUIRED V2 DESIGN`) | Rationale |
|---|---|---|---|
| **`ALG-1`** | **Base Score `B` Form (Resolves v1 vs Plan vs PDF Conflict)** | Adopt a **6-factor travel-only Base Score `B`** (`P, R, Q, O, C, N`, weights summing to `1.00` per category strategy, **NO `F` inside `B`**). When personalisation is active (`profile_status == OK`), compute `S = clip((1 - α(p))·B + α(p)·I - β·π, 0, 1)`; when personalisation is off, empty, or unavailable (`profile_status != OK`), **both `α` and `β·π` are disabled** (`S = B`). | Retains all granular travel signals from the PDF, maps cleanly to the Plan's 4-factor conceptual groups (`P`, `D=R`, `{Q,O}`, `{C,N}`), removes v1's `+0.18` `diet_bonus` overflow, and **eliminates `F` vs `I`/`π` double-counting** so disabling personalisation produces a 100% pure travel ranking (`S = B`). |
| **`ALG-2`** | **Unknown Quality Prior (`Q`)** | Unknown rating or unknown vote count sets `Q = unknown`, contributing a conservative **`0.50`** (`Q_UNKNOWN_PRIOR`, configurable) to `B` while displaying no rating in UI and discounting `κ`/`EC`. | Prevents unrated places from winning solely via a generous prior (`0.70`), while staying configurable if Task 4.10 calibration on sparse OSM regions requires adjustment. |
| **`ALG-3`** | **Unmapped Named POIs** | Retain valid **named** POIs with unmapped provider tags as `category = "unmapped"`, `I = 0.0`, `unmapped = True`, scored on `B` (`Default` strategy) with reduced `κ`. Reject in Stage 2/3 only if missing usable identity, valid coordinates, or name. | Reconciles PDF Stage 2 vs Stage 3 vs Stage 5 consistently; never guesses categories and never silently drops valid named landmarks. |
| **`ALG-4`** | **Mode-Aware Completeness `κ`, Single-Candidate `n = 1` & Stationary `m_ahead`** | (a) Explore `κ = known({rating, hours, mapped_category}) / 3`; Destination `κ = known({rating, hours, exact_detour, mapped_category}) / 4`. (b) Softmax runs over top-5 (shifted by `max_s`); for `n = 1`, `m = S_(1) - θ_S` and `p_(1)` is capped smoothly (`0.5 + 0.5·clip((S_(1)-θ_S)/0.25, 0, 1)`). (c) `m_ahead = 150 m` when `MOVING`, `-50 m` when `STATIONARY` / `DESTINATION_PREVIEW`. | Fixes Explore's permanent 25% `κ` penalty, eliminates `n = 1` `IndexError` and false `p_(1) = 1.0` overconfidence, and avoids hiding places next to parked users in preview mode. |
| **`ALG-5`** | **PDF Reference-Code & Safety Corrections** | (1) Compute `alpha_p` **inside** the per-candidate loop using `category_of(p)`. (2) Null-safe 5-tuple sort key `(-S, -B, -κ, detour_or_dist_or_inf, place_id)`. (3) Explicit `ProfileStatus` enum so `fallback_used = (status == LOAD_ERROR)` only. (4) Fast-path nudge restricted to positive signals (`f = +1`); dislikes go strictly to suppression + `π`. (5) Exact detour cap `M = 12` ONLY with batched `matrix()`/native detours, else `M = 3–5`. (6) Explore widening capped at `min(R_max, preferred_radius_m)`; hysteresis/repeat penalty re-clamped to `[0, 1]`. | Prevents runtime `TypeError`, Fuel Station personalisation leak, free-tier quota exhaustion, and false `fallback_used` telemetry. |

---

## 0. End-to-End 10-Stage Target Pipeline (RouteWise v2)

```mermaid
flowchart TD
    S0["Inputs: Validated GPS + Travel Context + User Profile + Versioned Config\n(Pure pipeline after Stage 1 network fetch)"] --> S1["Stage 1: Candidate Discovery\nExplore: radius r <= preferred_radius_m\nDestination: corridor half-width w ahead of GPS"]
    S1 --> S2["Stage 2: Validation & De-duplication\nID match OR (h <= 60 m & same category & sim_name >= 0.85)\nChain guard <= 25 m; deterministic completeness merge"]
    S2 --> S3["Stage 3: Hard Eligibility Filters (ONLY Removal Gate — I-1)\nPure 3-valued logic (Pass / Fail / Unknown)\nOutput: (eligible[], rejected[(p, reason)])"]
    S3 --> S3b["Budget-Guarded Exact Road Detour (Batched Matrix M=12 or Fallback M=3..5)\n+ Re-run Stage 3 Hard Detour & Open-at-ETA Check"]
    S3b --> S4["Stage 4: Travel-Only 6-Factor Base Score B in [0, 1] (ALG-1)\nCategory-specific strategy (P, R, Q, O, C, N — NO F inside B)\nUnknown component -> 0.5; tracked in mode-aware kappa & EC"]
    S4 --> S5["Stage 5: Interest Profile & Cosine Similarity I in [0, 1]\nNoisy-OR decay + parent propagation (rho = 0.4)\nSeparate negative penalty pi(p)"]
    S5 --> S6["Stage 6: Final Personalised Score S in [0, 1]\nIf profile_status != OK: alpha=0, beta_eff=0 -> S = B\nElse: S = clip((1 - alpha_p) * B + alpha_p * I - beta * pi, 0, 1)"]
    S6 --> S7["Stage 7: Deterministic Ranking, Hysteresis & MMR Diversity\nNull-safe sort: (-S, -B, -kappa, detour_or_dist, place_id)\nMMR display list (lambda_m = 0.8) + clamped anti-flicker h = 0.02"]
    S7 --> S8["Stage 8: Best-POI Selection & Confidence Gate\nTop-5 Softmax p_(1) (n=1 guarded), margin m, Conf = EC * p_(1)\nOutcome: ANNOUNCE_CONFIDENT | ANNOUNCE_CAUTIOUS | LIST_ONLY | NONE"]
    S8 --> S9["Stage 9: Proactive Announcement Gate\nDynamic look-ahead [v*45s, v*180s], exponential back-off cooldown,\nNav > Rec priority (10 s guard), voice preferences"]
    S9 --> S10{"Stage 10: Explicit User Action / Confirmation? (I-2, R12)"}
    S10 -->|"Confirmed Add Stop"| J["Transactional Cheapest-Insertion Stopover\noriginal_destination IMMUTABLE (I-3)\nKeep last valid route on reroute failure"]
    S10 -->|"Like / Save / Dislike / Skip"| L["Learning Loop & Authoritative Re-aggregation\n(Single skip != dislike; back-off only)"]
```

---

## Part A — Verified Existing RouteWise v1 Algorithms (`VERIFIED V1 IMPLEMENTATION`)

All equations, constants, and control paths below were verified directly from the v1 repository (`main` @ `560413d`) and cross-checked against [v1_recommendation_formula.md](file:///C:/Users/Admin/Desktop/MainPro/MainProject/docs/audit/v1_recommendation_formula.md).

### A.1 Seven-Factor `ExploreWeights` Formula + Additive `diet_bonus`

**Status:** `VERIFIED V1 IMPLEMENTATION`  
**Source:** [recommendation_engine.py](file:///C:/Users/Admin/Desktop/MainPro/MainProject/backend/app/services/recommendation_engine.py#L10-L20), [score_explore_candidates](file:///C:/Users/Admin/Desktop/MainPro/MainProject/backend/app/services/recommendation_engine.py#L249-L403), [score_route_candidates](file:///C:/Users/Admin/Desktop/MainPro/MainProject/backend/app/services/recommendation_engine.py#L405-L549).

$$S_{\text{v1}}(p) = \operatorname{clip}\!\Bigl(0.28\,f_{\text{pref}} + 0.26\,f_{\text{dist}} + 0.08\,f_{\text{qual}} + 0.08\,f_{\text{open}} + 0.12\,f_{\text{ctx}} + 0.08\,f_{\text{nov}} + 0.10\,f_{\text{aff}} + b_{\text{diet}},\; 0,\; 1\Bigr)$$

rounded to 4 decimal places (`round(..., 4)`).

| Factor | Weight | Verified Range | Actual v1 Implementation (Verified from Source) | Source File & Lines |
|---|---:|---|---|---|
| $f_{\text{pref}}$ | `0.28` | $\{0.25, 1.0\}$ | `1.0` if `cat` matches `focus_cat`, `purpose_cats`, or `pref_cats` (empty `preferences.categories` defaults to `DEFAULT_CATEGORIES`); else `0.25`. | `recommendation_engine.py` L299–L314, L456–L466 |
| $f_{\text{dist}}$ (Explore) | `0.26` | $[0.0, 1.0]$ | $\operatorname{clip}(1 - d_{\text{gps}} / \max(250, R),\; 0,\; 1)$; neutral `0.5` if `distance_meters is None`. | `recommendation_engine.py` L274, L320–L326 |
| $f_{\text{dist}}$ (Route) | `0.26` | $[0.0, 1.0]$ | `route_convenience`: $f_{\text{detour}} = \operatorname{clip}(1 - \Delta t / \max(1, \Delta t_{\max}), 0, 1)$ if routed detour exists; else $\operatorname{clip}(1 - d_\perp / 3000, 0, 1)$; else `0.5`. Blended with GPS proximity: $0.55\,\operatorname{clip}(1 - d_{\text{gps}} / R_{\text{pref}}, 0, 1) + 0.45\,f_{\text{detour}}$. *(Breakdown logs `detour_val`, not `route_convenience`.)* | `recommendation_engine.py` L473–L493, L527 |
| $f_{\text{qual}}$ | `0.08` | $[0.0, 1.0]$ | `0.5` if `rating is None`; else $\operatorname{clip}\bigl(\frac{1}{5}\bigl(\frac{v}{v+25}r + \frac{25}{v+25}\cdot 3.8\bigr), 0, 1\bigr)$ with $v = \max(0, \text{review\_count} \text{ or } 0)$. *(Divides by `5.0`, not `(r̃ - 1)/4`, and treats `votes=None` as `0`, returning `0.76` instead of `0.5`.)* | `recommendation_engine.py` L40–L53 |
| $f_{\text{open}}$ | `0.08` | $\{0.1, 0.5, 1.0\}$ | `1.0` if `open_now is True`; `0.1` if `False`; `0.5` if `None`. | `recommendation_engine.py` L334–L340, L498–L504 |
| $f_{\text{ctx}}$ | `0.12` | $\{0.5/0.55, 1.0\}$ | Hardcoded `local_hour` buckets (`6–10`, `11–14`, `15–18`, `19–21`, `22–5`) or `CONTEXT_PRESET_CATEGORIES` (Explore only). `1.0` if in bucket, else `0.5` (Explore) / `0.55` (Route). **Heading (`Dir`) is NOT implemented in v1.** | `recommendation_engine.py` L56–L67, L343–L353, L506 |
| $f_{\text{nov}}$ | `0.08` | $\{0.25, 1.0\}$ | `0.25` if `place_id in previously_shown_ids`; else `1.0` (no time decay). | `recommendation_engine.py` L356, L507 |
| $f_{\text{aff}}$ | `0.10` | $[0.1, 0.9]$ | $\operatorname{clip}(0.5 + a_{\text{cat}}, 0, 1)$ where $a_{\text{cat}} \in [-0.4, +0.4]$ sums `+0.12` per `saved|visited|selected` and `-0.10` per `dismissed|irrelevant` across all DB rows with **no recency decay and no deduplication**. | `recommendations.py` L79–L87; `recommendation_engine.py` L359–L360 |
| $b_{\text{diet}}$ | Additive (`+1.0`) | $[0.0, 0.18]$ | `+0.12` on dietary substring match in `name`/`categories` *(omits `place.dietary_tags`)* plus `+0.06` if `price_level` matches configured budget tier (`budget <= 1`, `moderate == 2`, `premium >= 3`), added outside the 1.0 weight sum before clamping. | `recommendation_engine.py` L185–L218 |

### A.2 Verified v1 Discovery, Geometry, Filtering, Sorting, Journey & Voice Behaviour

**Status:** `VERIFIED V1 IMPLEMENTATION`

- **Explore Discovery (`discovery_service.py` L25–L187):** Precision-6 base32 geohash cache (`~1.2 km × 0.6 km`), 500 m upward radius bucketing, 1800 s time bucket, Haversine distance (`R = 6,371,000 m`, `base.py` L31–L42), deduplication by `place_id` or `(name.lower(), round(lat, 4), round(lng, 4))`.
- **Destination Discovery & Detour (`route_service.py` L72–L602):**
  - Projects `origin` onto polyline via equirectangular tangent plane (`project_point_onto_polyline`), slices remaining route and lookahead window `= preferred_radius_m`, samples `origin` (`idx == 0`, full `preferred_radius_m`, `limit = 30`) + up to 3 corridor samples (`min(radius, 2000)`, `limit = 20`).
  - **Passed-place rule:** `s_place >= s_user - 150.0 m` (`is_place_ahead_on_route`, L187–L215).
  - **Enforced filters:** `d_gps <= preferred_radius_m`, `d_corridor <= min(preferred_radius_m, 2000 m)`, category match, verified budget ceiling, and dietary contradiction removal. **Gaps:** `max_detour_minutes` and `open_now == False` are NOT hard filters; rejected places/reasons are discarded.
  - **Top-$K$ detours (`top_k_detours = 3`, L573–L589):** Pre-sorts by `corridor_distances`, computes road detour via `compute_cached_route(origin, destination, [place])` for top 3 only. *(When client passes `route_geometry`, synthetic `base_route.duration_seconds` is approximated as `total_m / 11.1`, L461.)*
- **Sorting & Diversity (`ranking_service.py` L9–L49):** Removes `dismissed_place_ids`, sorts by `(-score, distance_meters, place_id)`, and applies a category band (`max_per_category_in_top = 3` when `focus_category is None`). Both Explore and Destination share `RecommendationEngine` + `RankingService`.
- **Journey State (`journey_service.py` L38–L455):** Enforces immutable `original_destination`, `MAX_PENDING_STOPS = 5`, sequential `_recompute_active_target()`, and preserves `last_valid` route on reroute failure. **Gap:** commits stop DB mutations before reroute outcome is known (non-transactional).
- **Voice & Proactive Announcements (`voice_provider.dart` L349–L1340):**
  - Confidence check is `confidence < 0.35` (`L896`, contradicting its `< 0.5` docstring at `L866`), with `1500 ms` duplicate suppression and `120 s` deictic `contextTtl`.
  - Routes utterances to backend Gemini (`POST /api/v1/voice/converse`) whenever `parsed == unknown || wordCount >= 6` (`L947`).
  - Proactive gate (`L445–L490`) checks mute/settings, `12 s` turn-instruction yield, cooldown (`30 s / 90 s / 180 s`), and `_announcedPlaceIds` — **no score floor, no confidence gate, no winner margin, no server-side lifecycle table**.
  - **Violates Rule R12:** `addStopOrNavigate`, `skipStop`, `completeStop`, and `clearDestination` mutate the journey immediately with **zero confirmation**.

---

## Part B — Target RouteWise v2 Algorithms (All 22 Specifications)

All numeric constants below are **`PROPOSED / NOT YET APPROVED` experimental starting values** (stored in versioned configuration and calibrated via Part C.3).

### 1. Location Validation & Travel-Context Detection
**Status:** `REQUIRED V2 DESIGN` (numeric acceptance bounds: `PROPOSED / NOT YET APPROVED`)
- **Purpose:** Reject invalid, stale, or teleported GPS fixes before discovery/announcements and determine operating mode (`EXPLORE`, `DESTINATION_PREVIEW`, `DESTINATION_ACTIVE`) and movement state (`MOVING`, `STATIONARY`, `UNCERTAIN`).
- **Inputs:** Latest GPS fix $(\phi, \lambda, \sigma_{\text{acc}}, v, \theta_h, t_{\text{fix}})$, prior valid fix, active route/destination, local timestamp.
- **Equations:**
  $$\text{valid\_coords} \iff \phi \in [-90, 90] \land \lambda \in [-180, 180] \land \neg(\phi = 0 \land \lambda = 0)$$
  $$\text{acceptable\_for\_announcement} \iff \text{valid\_coords} \land (\sigma_{\text{acc}} \le \sigma_{\max}) \land (t_{\text{now}} - t_{\text{fix}} \le \tau_{\text{age}}) \land \left(\frac{h(p_{\text{prev}}, p_{\text{curr}})}{\max(\Delta t, 1)} \le v_{\max}\right)$$
  - Smoothed speed: exponential moving average over `10 s`; heading $\theta_h$ used **only** when $v \ge 3\text{ m/s}$ with reliable accuracy.
- **Starting Config Defaults:** $\sigma_{\max} = 50\text{ m}$, $\tau_{\text{age}} = 10\text{ s}$ (configurable for rural/ghat reception), $v_{\max} = 55\text{ m/s}$.
- **Edge Cases / Fallback:** Low accuracy holds announcements without crashing; never substitute hardcoded coordinates.

### 2. Explore-Mode POI Discovery (No Destination)
**Status:** `REQUIRED V2 DESIGN` (adaptive widening constants: `PROPOSED / NOT YET APPROVED`)
- **Purpose:** Discover nearby candidates around current GPS without a destination, respecting the user's preferred radius ceiling (`ALG-5`) and strictly using `'nearby'` wording.
- **Pseudocode:**
  ```text
  r_cap = min(R_max, user.preferred_radius_meters)  # R_max = 10 km; never exceed user setting
  r = min(r_0, r_cap)                                # r_0 = 1.5 km starting radius
  for attempt in range(max_widenings + 1):           # max_widenings = 3
      raw = places_provider.nearby(origin, r, query_categories)  # budget-checked + cached
      if count_passing_stage3(raw) >= N_min or r >= r_cap:       # N_min = 8
          break
      r = min(2 * r, r_cap)
  ```
- **Edge Cases / Fallback:** Budget exhaustion returns cached results flagged `stale=True`; never claims places are `"ahead"` or `"on your route"`.

### 3. Destination-Mode Route-Aware POI Discovery
**Status:** `REQUIRED V2 DESIGN` (corridor width & triggers: `PROPOSED / NOT YET APPROVED`)
- **Purpose:** Discover POIs along the active or previewed route ahead of the user within provider budgets.
- **Equation:**
  $$w = \frac{\Delta d_{\max}}{2\,\kappa_c} \qquad (\text{e.g. } 5000 / 2.6 \approx 1.9\text{ km})$$
- **Processing Steps:** (1) If `PlaceProvider.along_route(polyline, w, categories)` is live-verified and Terms-compliant, call it once; (2) otherwise sample remaining polyline every $s = \max(5\text{ km}, L_{\text{len}}/10)$ (at most 10 `nearby()` calls, radius $1.2w$, always including `origin`) and union results; (3) keep places within $d_\perp \le w$ and ahead of user (capped at 150 by smallest $d_\perp$); (4) re-discover only on route change, $> 300\text{ m}$ movement / $> L/3$ progress, profile/feedback change, or cache expiry — never on every GPS tick.
- **Edge Cases / Fallback:** Routing failure preserves last valid route and sets `limited_mode=True`.

### 4. Geographic Distance, Route-Corridor Projection & Heading Relevance
**Status:** Haversine & segment projection: `VERIFIED V1 IMPLEMENTATION` (salvageable); Heading `Dir`: `PROPOSED / NOT YET APPROVED`
- **Equations:**
  - **Haversine (Domain-Guarded):** $a = \sin^2(\Delta\phi/2) + \cos\phi_1\cos\phi_2\sin^2(\Delta\lambda/2)$, $h(p_1, p_2) = 2R_E \arcsin(\sqrt{\operatorname{clip}(a, 0, 1)})$, $R_E = 6{,}371{,}008.8\text{ m}$.
  - **Local Planar Projection:** $x = R_E(\lambda - \lambda_0)\cos\phi_0$, $y = R_E(\phi - \phi_0)$ (radians):
    $$t = \operatorname{clip}\!\left(\frac{(p - a)\cdot(b - a)}{\|b - a\|^2},\; 0,\; 1\right), \quad d_\perp(p) = \min_{\text{seg}}\|p - (a + t(b - a))\|, \quad s(p) = L_{\text{before}} + t\|b - a\|$$
  - **Explore Heading Bearing (Soft Feature Only):**
    $$\theta_p = \operatorname{atan2}\bigl(\sin\Delta\lambda\cos\phi_2,\; \cos\phi_1\sin\phi_2 - \sin\phi_1\cos\phi_2\cos\Delta\lambda\bigr), \quad \text{Dir} = \max\!\left(0,\; 1 - \frac{\min(|\theta_h - \theta_p|, 360^\circ - |\theta_h - \theta_p|)}{180^\circ}\right)$$
- **Edge Cases / Fallback:** Zero-length segment sets $t = 0$; below $3\text{ m/s}$ or poor heading accuracy set $\omega = 0$; never used in Destination mode.

### 5. Along-Route Distance & Road-Network Detour Calculation
**Status:** `REQUIRED V2 DESIGN` (batched matrix vs individual fallback cap `ALG-5`: `PROPOSED / NOT YET APPROVED`)
- **Three Strictly Separate Measures:** (1) Straight-line $h(o, p)$, (2) Along-route ahead $s(p) - s(o)$, (3) Road-network detour $(\Delta t, \Delta d)$. Never conflated in data models or speech.
- **Equations:**
  - **Cheap Corridor Pre-Estimate (Triage Only — NEVER for Eligibility or Speech):** $\Delta d_{\text{est}} \approx 2\,d_\perp\,\kappa_c$ ($\kappa_c \approx 1.3$).
  - **Exact Road-Network Insertion Detour (Top-$M$ Only):**
    $$\Delta t(p) = t(o \to p) + t(p \to g) - t(o \to g), \qquad \Delta d(p) = d(o \to p) + d(p \to g) - d(o \to g)$$
- **Budget-Safe Execution (`ALG-5`):**
  - When `RoutingProvider.matrix()` (e.g. ORS Matrix V2 or Geoapify Route Matrix) is verified: compute `t(o -> p_i)` and `t(p_i -> g)` for up to **$M = 12$** candidates in **1–2 batched matrix calls**.
  - When falling back to individual `route()` calls: cap strictly at **$M = 3\text{--}5$** to protect daily free quotas.
- **Edge Cases / Fallback:** On routing failure, `detour = None` (`unknown`); candidate remains `LIST_ONLY` (not announceable, not addable).

### 6. Candidate Normalisation & Duplicate Detection
**Status:** `REQUIRED V2 DESIGN` (similarity thresholds & chain guard: `PROPOSED / NOT YET APPROVED`)
- **Equations:**
  $$\text{duplicate}(p_1, p_2) \iff \text{same\_stable\_ID} \;\lor\; \Bigl(h(p_1, p_2) \le 60\text{ m} \;\land\; \text{same\_top\_category} \;\land\; \text{sim}_{\text{name}}(p_1, p_2) \ge 0.85\Bigr)$$
  $$\text{sim}_{\text{name}}(n_1, n_2) = \max\!\left(\operatorname{JW}(n_1, n_2),\; \frac{|T_1 \cap T_2|}{|T_1 \cup T_2|}\right)$$
- **Chain-Branch Guard:** When normalised name matches a known chain, require $h(p_1, p_2) \le 25\text{ m}$ OR matching address/phone.
- **Deterministic Merge:** Keep highest verified field completeness (tie-break: lexicographically smaller `place_id`), backfill `None` fields, union tags, never average ratings across providers (keep larger vote count). Retain named unmapped POIs flagged `category = "unmapped"` (`ALG-3`).

### 7. POI Data Validation & Freshness
**Status:** `REQUIRED V2 DESIGN` (freshness decay $\tau_f$: `PROPOSED / NOT YET APPROVED`)
- **Equations:**
  $$\varphi_i = \exp\!\left(-\frac{\text{age}_i}{\tau_{f, i}}\right), \qquad \tau_f \in \{90\text{ d rating},\; 30\text{ d hours},\; 180\text{ d price}\}, \qquad EC = \kappa \cdot (0.5 + 0.5\,\bar{\varphi})$$
- **Provider Fallback:** When providers do not supply per-field verification ages, compute `age` from record `fetched_at` (so fresh responses yield $\bar{\varphi} = 1.0, EC = \kappa$).

### 8. Hard Eligibility Filtering (Pure Three-Valued Logic — Invariant `I-1` / Rule R10)
**Status:** `REQUIRED V2 DESIGN`
- **Purpose:** Pure function returning `(eligible, rejected_with_reasons)` — the **only** removal gate after de-duplication. Three-valued logic (`PASS | FAIL | UNKNOWN`): only verified `FAIL` removes a candidate; `UNKNOWN` passes (except invalid coordinates/missing name) and flags missingness for `κ`/`EC`.
- **Opening-at-Arrival Rule:**
  $$\text{ETA}(p) = t_{\text{now}} + t(o \to p), \qquad \text{open\_enough}(p) \iff \text{closes}(p) - \text{ETA}(p) \ge t_{\text{dwell}}(\text{category})$$
  *(Starting dwell times: restaurant `40 min`, cafe `20 min`, attraction `45 min`, viewpoint `15 min`, fuel `7 min`, rest stop `10 min`. Falls back to `open_now` boolean when structured closing timestamp is unavailable.)*
- **Complete Hard Rules:** (1) `INVALID_COORDS`, (2) `OUTSIDE_AREA` (Explore $h > r$; Destination $d_\perp > w$), (3) `NOT_AHEAD` (Destination: $s(p) \le s(o) + m_{\text{ahead}}$ with $m_{\text{ahead}} = 150\text{ m}$ when `MOVING`, $-50\text{ m}$ when `STATIONARY`/preview per `ALG-4`), (4) `EXCEEDS_MAX_DETOUR` (exact $\Delta t > \Delta t_{\max}$ or $\Delta d > \Delta d_{\max}$; unknown $\to$ `LIST_ONLY`), (5) `EXCEEDS_BUDGET` (verified above ceiling), (6) `STRICT_DIET_VIOLATION` (verified incompatible), (7) `EXCLUDED_CATEGORY` (explicit always outweighs inferred), (8) `CLOSED_AT_ETA` (verified closed or $< t_{\text{dwell}}$), (9) `ALREADY_DONE` (completed/skipped/planned stop), (10) `USER_SUPPRESSED` (`not_interested`/`dislike` within $T_{\text{sup}} = 30\text{ d}$), (11) `PERMANENTLY_CLOSED_OR_UNSAFE`, (12) `INSUFFICIENT_INFO` (no usable identity or name; named unmapped POIs pass per `ALG-3`).

### 9. Explicit User-Preference Matching ($P$)
**Status:** `REQUIRED V2 DESIGN` ($\beta_P = 0.5$: `PROPOSED / NOT YET APPROVED`)
- **Equations:**
  $$P(p) = \beta_P \cdot \text{CategoryMatch}(p) + (1 - \beta_P) \cdot \text{AttributeMatch}(p), \qquad \beta_P = 0.5$$
  $$\text{AttributeMatch}(p) = \frac{\sum_{j \in K} q_j\, m_j(p)}{\sum_{j \in K} q_j} \qquad (\text{or } 0.5 \text{ if } K = \emptyset)$$
- **Variables:** `CategoryMatch` = `1.0` (exact selected subcategory), `0.6` (selected parent category), `0.5` (no preferences declared), `0.2` (preferences exist, none match); $K$ = category-applicable attributes **actually supplied** (unknowns excluded from $K$, reflected in $\kappa$).

### 10. Category-Specific Ranking & Travel-Only Base Score ($B$) — **Resolved (`ALG-1`)**
**Status:** `REQUIRED V2 DESIGN` (re-normalised 6-factor starting weights: `PROPOSED / NOT YET APPROVED`)
- **Resolved Travel-Only Formula (`ALG-1` — NO `F` inside `B`):**
  $$B(p) = \sum_{k \in \{P, R, Q, O, C, N\}} w_k^{(c)}\,s_k(p), \qquad \sum_{k} w_k^{(c)} = 1.00, \qquad s_k \in [0, 1]$$
  *(Any unknown component $s_k$ substitutes `0.50`.)*
- **Component Equations:**
  - **Route Suitability $R$:** Destination $R = \max(0, 1 - (\Delta t / \Delta t_{\max})^\gamma)$ with $\gamma = 1.5$; Explore $R = (1 - \omega)\exp(-h(o, p)/d_0) + \omega\,\text{Dir}$ with $d_0 = 1500\text{ m}$, $\omega = 0.25$ if heading reliable else `0`.
  - **Opening Fit $O$:** `1.0` if open throughout dwell; else $\operatorname{clip}((\text{closes} - \text{ETA})/(2 t_{\text{dwell}}), 0, 1)$; unknown $\to 0.5$.
  - **Context Fit $C$:** Config lookup table by `(category, local_time_bucket)` $\in [0, 1]$.
  - **Novelty $N$:** `1.0` if never announced/visited; else $1 - \exp(-\Delta\text{days}/\tau_N)$ with $\tau_N = 14\text{ days}$.
- **Resolved Category Strategy Starting Weights (`PROPOSED / NOT YET APPROVED` — re-normalised from PDF Table 9.2 with `F` moved cleanly to Stage 5–6; every row sums to exact `1.00`):**

| Category Strategy | $P$ | $R$ | $Q$ | $O$ | $C$ | $N$ | $\sum w$ | $\alpha_{\max}^{(c)}$ | Notes |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---|
| **Default** | `.31` | `.29` | `.09` | `.09` | `.13` | `.09` | `1.00` | `.25` | Pure travel baseline (maps cleanly to Plan 4-factor groups) |
| **Restaurant / Cafe** | `.28` | `.24` | `.17` | `.13` | `.13` | `.05` | `1.00` | `.25` | Cuisine/diet/price in $P$; strict diet is Stage 3 hard filter |
| **Tourist Attraction** | `.19` | `.25` | `.15` | `.10` | `.15` | `.16` | `1.00` | `.25` | High novelty & attraction quality; interests blended via $\alpha$ |
| **Nature / Outdoor** | `.18` | `.24` | `.14` | `.10` | `.18` | `.16` | `1.00` | `.25` | Daylight/time-of-day context $C$ weighted higher for outdoor viewpoints & waterfalls |
| **Shopping** | `.25` | `.26` | `.14` | `.15` | `.14` | `.06` | `1.00` | `.20` | Opening hours & convenience balanced with shopping interest |
| **Entertainment** | `.24` | `.22` | `.15` | `.14` | `.16` | `.09` | `1.00` | `.25` | Evening/weekend context $C$ & interest affinity emphasised |
| **Fuel Station** | `.06` | `.50` | `.05` | `.22` | `.17` | `.00` | `1.00` | `.00` | Pure utility: $\alpha = 0$ (interests completely ignored) |
| **Rest Stop** | `.26` | `.42` | `.05` | `.11` | `.16` | `.00` | `1.00` | `.05` | Facility match in $P$; minimal taste influence |

### 11. Quality ($Q$) & Evidence-Confidence ($EC$) Calculation (`ALG-2`)
**Status:** Bayesian quality concept: `VERIFIED V1 IMPLEMENTATION`; PDF scaling `(r̃ - 1)/4` (`m = 50`) & `EC`: `PROPOSED / NOT YET APPROVED`
- **Equations:**
  $$\tilde{r} = \frac{v \cdot r + m \cdot \mu}{v + m}, \qquad Q = \frac{\tilde{r} - 1}{4} \in [0, 1] \qquad (m = 50,\; \mu = 3.8 \text{ or pool mean if } \ge 30 \text{ rated places})$$
  - If `rating is None` OR `votes is None`: $Q$ is `unknown` $\to$ contributes conservative `Q_UNKNOWN_PRIOR = 0.50` (`ALG-2`) to $B$; UI shows no rating.
  - $EC = \kappa \cdot (0.5 + 0.5\bar{\varphi})$ using mode-aware $\kappa$ (`ALG-4`).

### 12. Interest-Vector Construction & Cosine Similarity ($I$)
**Status:** `REQUIRED V2 DESIGN` ($\rho = 0.4$: `PROPOSED / NOT YET APPROVED`)
- **Equations:** $u_k = s_k \cdot c_k$ for active nodes; $v_k = 1.0$ on mapped nodes; parent propagation $x_{\text{parent}(k)} \leftarrow \max(x_{\text{parent}(k)}, \rho x_k)$ ($\rho = 0.4$) on both $U$ and $V$;
  $$I(p) = \frac{U \cdot V(p)}{\|U\|_2 \cdot \|V(p)\|_2} \in [0, 1]$$
- **Edge Cases:** $\|U\|_2 = 0 \implies I = \text{None}, \alpha = 0$; $\|V\|_2 = 0 \implies I = 0$, flagged `unmapped` (`ALG-3`). Negative interests are never negative entries in $U$.

### 13. Recency Decay & Multi-Source Interest Signal Aggregation
**Status:** `REQUIRED V2 DESIGN` (source reliabilities & caps: `PROPOSED / NOT YET APPROVED`)
- **Authoritative Noisy-OR Score:**
  $$s_k = 1 - \prod_{e}\Bigl(1 - \tilde{w}_e \exp(-\lambda \Delta t_e)\Bigr), \qquad \tilde{w}_e = \frac{w_e}{w_{\max}} \cdot q_e, \qquad \lambda = \frac{\ln 2}{60}$$
  with $w_e \in \{\text{explicit}:5, \text{saved}:4, \text{repeated\_search}:3, \text{like}:3, \text{accept}:3, \text{view}:1\}$, $w_{\max} = 5$, explicit manual interests non-decaying until removed, source reliabilities $q_e \in \{0.90\text{ manual}, 0.70\text{ save}, 0.60\text{ like/accept}, 0.50\text{ repeated search}, 0.40\text{ imported}, 0.35\text{ confirmed share}, 0.30\text{ view}\}$.
- **Anti-Inflation:** Dedupe by `(user, type, place_or_keyword, day)`; cap $n_{\text{cap}} = 3$ events per type per node per 30-day window.
- **Node & Profile Confidence:**
  $$c_k = 1 - \prod_{j \in \text{distinct sources}}(1 - q_j), \qquad C_p = \left(\frac{\sum_k s_k c_k}{\sum_k s_k}\right) \cdot \min\!\left(1,\; \frac{N_{\text{act}}}{3}\right)$$
- **Separate Category Negative Penalty $\pi(p)$:**
  $$\pi(p) = \max_{k \in \text{tags}(p)}\left[1 - \prod_{e \in \text{neg}(k)}\bigl(1 - \tilde{w}_e \exp(-\lambda_n \Delta t_e)\bigr)\right]$$
  *(Repeated skips count as weak negative $\le 0.2$ only after $\ge 5$ skips of one category in 14 days without other engagement.)*
- **Positive-Only Fast-Path Update (`ALG-5`):** Between authoritative recomputations, positive events may nudge $u_k$ upward (`clip(u_k + η, 0, 1)`), always overwritten by authoritative Eq. (8.1). Dislikes NEVER subtract from $u_k$; they update Stage 3 suppression and $\pi(p)$ only.

### 14. Confidence-Aware Personalisation Blending ($\alpha$ & $\beta_{\text{eff}}$)
**Status:** `REQUIRED V2 DESIGN` ($\alpha_{\max} = 0.25, C_{\text{full}} = 0.7, \beta = 0.15$: `PROPOSED / NOT YET APPROVED`)
- **Per-Candidate Equations (`ALG-1` & `ALG-5` fix):**
  $$\alpha(p) = \begin{cases} 0 & \text{if } \text{profile\_status} \neq \text{OK} \lor I(p) = \text{None} \\ \alpha_{\max}^{(\text{cat}(p))} \cdot \min\!\left(1,\; \dfrac{C_p}{C_{\text{full}}}\right) & \text{otherwise} \end{cases}, \qquad \beta_{\text{eff}} = \begin{cases} 0 & \text{if } \text{profile\_status} \neq \text{OK} \\ \beta & \text{if } \text{profile\_status} = \text{OK} \end{cases}$$
- **Sensitivity Bound:** Reversing $B_1 > B_2$ via positive similarity alone requires $B_1 - B_2 < \frac{\alpha}{1 - \alpha}$ ($< 0.333$ at $\alpha = 0.25$).
- **Fail-Soft Status (`ALG-5`):** `ProfileStatus` is `OK | EMPTY | DISABLED | LOAD_ERROR`; `fallback_used = (status == LOAD_ERROR)`. When `profile_status != OK`, **both** $\alpha(p) = 0$ and $\beta_{\text{eff}} = 0$, guaranteeing $S(p) \equiv B(p)$.

### 15. Final POI Scoring & Deterministic Ranking
**Status:** `REQUIRED V2 DESIGN` ($\beta = 0.15$: `PROPOSED / NOT YET APPROVED`)
- **Final Score (Both $\alpha$ and $\beta\pi$ Disabled When Personalisation Is Off/Empty/Failed):**
  $$S(p) = \begin{cases} B(p) & \text{if } \text{profile\_status} \neq \text{OK} \\[4pt] \operatorname{clip}\!\Bigl((1 - \alpha(p))\,B(p) + \alpha(p)\,I(p) - \beta_{\text{eff}}\,\pi(p),\; 0,\; 1\Bigr) & \text{if } \text{profile\_status} = \text{OK} \end{cases}$$
  *(When `profile_status == OK` and `I(p)` is `None` / unmapped, $\alpha(p) = 0$ and $\pi(p) = 0$, so $S(p) = B(p)$ cleanly.)*
- **Null-Safe Deterministic Sort Key (`ALG-5`):**
  $$\text{sort\_key}(p) = \Bigl(-\operatorname{round}(S, 6),\; -\operatorname{round}(B, 6),\; -\operatorname{round}(\kappa, 6),\; d_{\text{tie}}(p),\; p.\text{place\_id}\Bigr)$$
  where $d_{\text{tie}}(p) = \Delta t(p)$ if known, else $h(o, p)$ if known, else $+\infty$.

### 16. Automatic Best-POI Selection
**Status:** `REQUIRED V2 DESIGN` (full 10-step gate in **Part E**). Outputs `ANNOUNCE_CONFIDENT | ANNOUNCE_CAUTIOUS | LIST_ONLY | NONE`; never modifies the journey (`I-2`).

### 17. Winner-Margin & Minimum-Confidence Checks (`ALG-4`)
**Status:** `REQUIRED V2 DESIGN` (starting thresholds: `PROPOSED / NOT YET APPROVED`)
- **Equations (Top-5 Numerically Stable Softmax + $n = 1$ Guard):**
  - Let $\text{top} = \text{ranked}[:5]$, $S^* = \max_{j \in \text{top}} S_j$.
  - If $n \ge 2$:
    $$m = S_{(1)} - S_{(2)}, \qquad p_{(1)} = \frac{\exp((S_{(1)} - S^*)/T)}{\sum_{j \in \text{top}} \exp((S_j - S^*)/T)}, \qquad T = 0.05$$
  - If $n = 1$ (`ALG-4`):
    $$m = S_{(1)} - \theta_S, \qquad p_{(1)} = 0.5 + 0.5 \cdot \operatorname{clip}\!\left(\frac{S_{(1)} - \theta_S}{0.25},\; 0,\; 1\right)$$
  - **Confidence:** $\text{Conf} = EC \cdot p_{(1)}$.
- **Starting Thresholds:** $\theta_S = 0.55$, $\delta = 0.03$, $\theta_c = 0.35$.

### 18. Recommendation Diversity, Anti-Flicker Hysteresis & Cooldown
**Status:** `REQUIRED V2 DESIGN` (constants: `PROPOSED / NOT YET APPROVED`)
- **MMR Display List:** $\text{next} = \arg\max_{i \notin \text{Sel}}[\lambda_m S_i - (1-\lambda_m)\max_{j \in \text{Sel}}\operatorname{sim}(i, j)]$, $\lambda_m = 0.8$ (`sim = 1.0` same subcategory, `0.5` same category, `0` otherwise).
- **Voice Category Repeat Penalty & Anti-Flicker Hysteresis (`ALG-5` clamped):**
  - $S \leftarrow \operatorname{clip}(S - 0.05 \cdot c_{\text{last3}},\; 0,\; 1)$; $S_{\text{sel}} \leftarrow \operatorname{clip}(S_{\text{sel}} + 0.02,\; 0,\; 1)$ while currently selected place stays eligible.
- **Exponential Back-Off Cooldown:** $\text{cooldown}_n = \min(900\text{ s},\; 120\text{ s} \cdot 2^n)$ where $n$ counts consecutive ignored announcements (no reply within `12 s`); any engagement resets $n = 0$.
- **Optional Exploration (OFF by default):** Display-only seeded bonus $e = 0.03(1 - c_k)$ — never used for voice announcements.

### 19. Truthful Recommendation Explanation (`I-5`, `I-6`)
**Status:** `REQUIRED V2 DESIGN`
- Every explanation traces strictly to `{matched_nodes, evidence_sources, B, I, α, S, exact_detour}`. Never cites YouTube/Instagram/Facebook unless processed evidence from that platform contributed; never displays `None` metadata as values; Explore mode never uses `'ahead on your route'`; `ANNOUNCE_CAUTIOUS` uses hedged phrasing.

### 20. Feedback-Based Adaptation & Negative Suppression
**Status:** `REQUIRED V2 DESIGN`
- `Accept/add stop` (w=3), `Like/Save` (w=3/4), `Follow-up/Open details` (w=1, once/place/day) feed Stage 5 positive profile.
- `Dislike/Not interested` triggers Stage 3 hard suppression ($T_{\text{sup}} = 30\text{ d}$) + Stage 5 category negative penalty $\pi(p)$.
- Single `Skip/Ignore` triggers cooldown back-off ONLY (never dislike); $\ge 5$ skips of one category in 14 days without engagement applies weak $\pi \le 0.2$.
- **Sensitive-Trait Deny-List (Rule R15):** Hard blocklist prevents inferring/storing religion, health, orientation, political views, or protected attributes.

### 21. Proactive Voice-Announcement Eligibility & Lifecycle
**Status:** `REQUIRED V2 DESIGN` (window constants: `PROPOSED / NOT YET APPROVED`)
- **Lifecycle (`recommendation_events`):** `discovered -> eligible -> ranked -> selected -> announced -> accepted|rejected|skipped -> visited|expired`.
- **Look-Ahead Window:** Destination $v \cdot 45\text{ s} \le s(p) - s(o) \le v \cdot 180\text{ s}$ (smoothed speed floor $v \ge 3\text{ m/s}$); Explore $100\text{ m} \le h(o, p) \le 1500\text{ m}$.
- **All Gate Conditions Must Hold:** `ANNOUNCE_CONFIDENT|CAUTIOUS`, inside window, not already announced (or 2 h timer expired), global cooldown elapsed, **no nav instruction due within `10 s` & TTS idle (Nav > Rec priority)**, proactive voice enabled & unmuted, not in pending-confirmation dialogue. Every `HOLD(reason)` is logged.

### 22. Journey-State Transitions & Stopover Handling (`I-2`, `I-3`)
**Status:** Destination Invariant: `VERIFIED V1 IMPLEMENTATION`; Cheapest-Insertion, Confirmation Gate & Transactional Swap: `REQUIRED V2 DESIGN`
- Ordered journey $o \to s_1 \to \dots \to s_k \to D$ with immutable $D$ (`original_destination`).
- **Cheapest Insertion:** $j^* = \arg\min_j [t(n_j \to p) + t(p \to n_{j+1}) - t(n_j \to n_{j+1})]$ (positions before completed stops excluded).
- **Mandatory Rules:** (1) Explicit spoken/tap confirmation naming exact extra minutes (**silence is NOT consent**); (2) total detour check $\le \Delta t_{\max}$; (3) atomic transactional swap (on reroute failure, retain last valid route, stops, and $D$ completely unchanged); (4) completion at `< 60 m` (or route-snapped `< 60 m` for `10 s`), distinct from `skipped`.

---

## Part C — Mathematical Models, Worked Examples & Offline Evaluation

### C.1 Consolidated Mathematical Models & Assumptions
*(See Part B for exact equations; all weights/thresholds are experimental starting values.)*
- **Haversine (`R = 6,371,008.8 m`, clamped `a`):** Spherical straight-line approximation ($<0.3\%$ error $<50\text{ km}$); never used as road detour.
- **Local Planar Projection & Chainage:** Accurate on sparse straight highways and curves over local segments ($<50\text{ km}$).
- **Non-Linear Detour Decay (`γ = 1.5`) & Explore Exponential Decay (`d_0 = 1500 m`):** Penalises near-cap detours steeply while keeping minor detours cheap.
- **Bayesian Quality (`m = 50, μ = 3.8`, `(r̃ - 1)/4`):** Smooths low-vote outliers; degrades conservatively to `0.50` when ratings/votes are missing (`ALG-2`).
- **Cosine Similarity + Parent Expansion (`ρ = 0.4`) & Noisy-OR Decay (`T_1/2 = 60 d`, `n_cap = 3/30 d`):** Scale-invariant non-negative alignment + bounded diminishing-returns evidence aggregation.
- **Bounded Personalised Blend (`S = clip((1-α)B + αI - βπ, 0, 1)`):** Guarantees base-gap reversal bound $B_1 - B_2 < \alpha / (1 - \alpha)$.
- **MMR Diversity (`λ_m = 0.8`), Top-5 Softmax (`T = 0.05`), Evidence Confidence (`EC = κ(0.5 + 0.5φ̄)`), Exponential Back-Off (`120 s · 2^n`), Cheapest Insertion.**

### C.2 Reproducible Worked Examples (From PDF Section 14)

- **Example 1 (Personalisation Re-Ordering Close Travel Candidates, $\alpha = 0.250$, $\Delta t_{\max} = 15\text{ min}$):**
  - Place F (`Waterfall trailhead`, $\Delta t = 22\text{ min}$) is **rejected in Stage 3** before scoring despite high waterfall interest.
  - Standard ($\alpha = 0$) ranks Vegetarian Restaurant B (`B = 0.796`, $\Delta t = 3\text{ min}$) #1 and Waterfall Viewpoint A (`B = 0.720`, $\Delta t = 6\text{ min}$) #2 (gap `0.076 < 0.333`).
  - Personalised ($\alpha = 0.250$): A (`I = 0.701`) rises to #1 (`S = 0.716`) over B (`I = 0.263`, `S = 0.663`, margin `m = 0.053 >= 0.03`, `p_(1) = 0.713`, `κ = 1.0`, `Conf = 0.713 >= 0.35`) $\implies$ **`ANNOUNCE_CONFIDENT`**. Place D (unknown rating/hours, `κ = 0.50`) cannot be announced confidently even if ranked #1.
- **Example 2 (Plan 4-Factor Form, $\alpha = 0.20$, Arithmetic Verified):**
  - Cafe A (`P=.90, D=.80, Q=.85, C=.90` $\to$ `B = 0.8600`, `I = 0.90` $\to$ `S = 0.8680`) remains #1 over Restaurant B (`B = 0.8475, I = 0.60 -> S = 0.7980`, margin `0.070`) and Attraction C (`B = 0.7275, I = 0.40 -> S = 0.6620`). *(Corrects earlier draft slips `0.8625 / 0.8425 / 0.7125`.)*

### C.3 Offline Evaluation Harness & Calibration Protocol (`REQUIRED V2 DESIGN`)
- Frozen candidate sets + team-graded relevance (`0..3`) across **Profiles A–D** + a held-out profile to prevent overfitting.
- Metrics: **Precision@K**, **Recall@K**, **NDCG@K**, **MRR**, **Kendall $\tau$**, **Constraint violations (MUST = 0)**, acceptance rate, diversity, intent accuracy, skip/false-announcement rate, fallback rate, p50/p95 latency.
- Every calibrated parameter set is version-tagged (`config_version`) and logged with every recommendation for full reproducibility.

---

## Part D — Resolved Scoring-Formula Conflict Comparison

| Formula Variant | Equation | Clean $\alpha = 0$ Personalisation-Off Baseline? | Resolution Status |
|---|---|---|---|
| **Existing v1** (`VERIFIED V1 IMPLEMENTATION`) | $0.28P + 0.26R + 0.08Q + 0.08O + 0.12C + 0.08N + 0.10F + b_{\text{diet}}$ clamped `[0,1]` | **NO** (`F` baked in + `diet_bonus` overflow) | **Retired** (reference only) |
| **Plan 4-Factor Form** (`REQUIRED V2 DESIGN` conceptual view) | $B = 0.35P + 0.30D + 0.20Q + 0.15C$ + $S = (1-\alpha)B + \alpha I - \beta\pi$ | **YES** | **Preserved as conceptual rollup** (`P`, `R`, `{Q,O}`, `{C,N}`) |
| **Raw PDF 7-Factor Form** | $B = 0.28P + 0.26R + 0.08Q + 0.08O + 0.12C + 0.08N + 0.10F$ + $S = (1-\alpha)B + \alpha I - \beta\pi$ | **NO** (double-counts `F` with `I`/`π`; leaks `F` when $\alpha = 0$) | **Corrected by `ALG-1`** |
| **Adopted v2 6-Factor Travel-Only Form (`ALG-1`)** | $B = \sum_{k \in \{P,R,Q,O,C,N\}} w_k^{(c)} s_k$ ($\sum w = 1$, NO `F`); if `profile_status != OK` then $S = B$ ($\alpha = 0, \beta_{\text{eff}} = 0$), else $S = \operatorname{clip}((1-\alpha(p))B + \alpha(p)I - \beta\pi, 0, 1)$ | **YES (100% pure travel baseline: both $\alpha$ and $\beta\pi$ disabled when off)** | **CONDITIONALLY APPROVED FOR `routewise_v2/`** |

---

## Part E — Exact Best-POI Selection Decision Logic (`REQUIRED V2 DESIGN`)

1. **Retrieve Candidates** (Stage 1: Explore nearby or Destination corridor).
2. **Validate, De-duplicate & Hard-Filter** (Stages 2–3: pure 3-valued logic `(eligible, rejected)`).
3. **Compute Exact Road Detours & Ranking Features** (top-$M$ matrix/route detours, re-verify Stage 3 detour & open-at-ETA, compute $P, R, Q, O, C, N, \kappa, \bar{\varphi}, EC, I, \pi, \alpha(p)$).
4. **Score & Deterministically Sort** (Stage 6–7: null-safe 5-tuple sort, clamped hysteresis/repeat penalty, MMR display list).
5. **Inspect Top Candidate** ($p_{(1)}$, $p_{(2)}$). If $n = 0 \implies$ **`NONE`**.
6. **Check Minimum Score:** $S_{(1)} \ge \theta_S$ (`0.55`). If failed (or Destination exact detour unknown) $\implies$ **`LIST_ONLY`**.
7. **Check Evidence Confidence:** $\text{Conf} = EC \cdot p_{(1)} \ge \theta_c$ (`0.35`, using mode-aware $\kappa$ and $n = 1$ guard).
8. **Check Winner Margin:** $m \ge \delta$ (`0.03`).
9. **Select Confident Best:** Steps 6, 7, 8 ALL pass (and exact detour known & within limit in Destination mode) $\implies$ **`ANNOUNCE_CONFIDENT`** (passes to Stage 9 Announcement Gate).
10. **Weak Evidence / Empty Pool:** Step 6 passes (detour known in Destination) but Step 7 or 8 fails $\implies$ **`ANNOUNCE_CAUTIOUS`** (hedged wording / top-2 options, NEVER `"the best"`). Otherwise **`LIST_ONLY`** or **`NONE`**.

**Global Invariants (`I-1`–`I-6`):** Zero ineligible outputs (`I-1`); selecting/announcing **never** mutates the journey without explicit user confirmation (`I-2` / Rule R12); `original_destination` immutable (`I-3`); byte-identical deterministic ranking (`I-4`); traceable explanations with zero false platform claims (`I-5`); unknown fields never displayed as values (`I-6`).

---

## Part F — Resolved Audit of Attached PDF Issues & Section 19 v1 Checklist

All **11** issues caught in the attached PDF are resolved directly in Parts B–E via Decisions `ALG-1`–`ALG-5`:
1. **Per-category `alpha_max` outside loop (p. 18)** $\to$ fixed inside `for p in elig:` (`ALG-5`).
2. **Feedback `F` double-counting & personalisation-off leak (Sec. 7.6/9.2)** $\to$ removed `F` from `B`, adopting 6-factor travel-only `B` (`ALG-1`).
3. **Sort key missing `-κ` and crashing on `detour_min = None` (p. 12 vs p. 18)** $\to$ fixed null-safe 5-tuple key (`ALG-5`).
4. **Quality prior `0.70` vs unknown `0.50` gap (Eq. 7.4)** $\to$ explicitly adopted conservative `Q_UNKNOWN_PRIOR = 0.50` (`ALG-2`).
5. **Explore `κ <= 0.75` ceiling & Stage 2/3/5 unmapped-category contradiction** $\to$ mode-aware `κ` (`ALG-4`) & unified unmapped named POI retention (`ALG-3`).
6. **Single-candidate `n = 1` softmax/margin bug & stationary `m_ahead = 150 m` gap** $\to$ explicit `n = 1` cap, top-5 shifted softmax, and movement-aware `m_ahead` (`ALG-4`).
7. **`M = 12` exact routing calls exhausting free-tier quotas** $\to$ `M = 12` only with batched `matrix()` / native `routingSummaries` (e.g. Google Routes `computeRouteMatrix` / Places `routingSummaries`); `M = 3–5` on single-route fallback (`ALG-5`).
8. **Fast-path dislike mutating positive `u_k` & `fallback_used` conflating empty vs error** $\to$ positive-only fast-path & `ProfileStatus` enum (`ALG-5`).
9. **Provider-dependent `closes(p)` timestamps & per-field verification ages** $\to$ marked `[UNVERIFIED]`; fall back to `open_now` and record `fetched_at`.
10. **Explore radius widening ignoring `preferred_radius_meters` & unclamped hysteresis** $\to$ capped at `min(R_max, preferred_radius_meters)` and re-clamped `[0, 1]` (`ALG-5`).
11. **GPS strictness (`50 m / 10 s`) on rural/ghat roads** $\to$ configurable defaults calibrated during physical-device testing.

### Verified v1 Status for PDF Section 19 Checklist (`main` @ `560413d`)
- **v1 Base Formula:** 7-factor `ExploreWeights` + additive `diet_bonus` `[0, 0.18]` clamped `[0, 1]` ([recommendation_engine.py](file:///C:/Users/Admin/Desktop/MainPro/MainProject/backend/app/services/recommendation_engine.py)).
- **v1 Backend vs Flutter Split:** Discovery, chainage/detours, scoring, diversity, journey state = backend; voice parsing, turn guidance, proactive cooldown = Flutter (+ optional backend Gemini).
- **v1 Heading & Time-of-Day:** `local_hour` active; GPS heading `Dir` NOT implemented.
- **v1 Shared Service:** Both Explore & Destination use `RecommendationEngine` + `RankingService`.
- **v1 Selection Gate / Social Interests / Evaluation Harness:** All confirmed **ABSENT** in v1; built fresh in `routewise_v2/`.
