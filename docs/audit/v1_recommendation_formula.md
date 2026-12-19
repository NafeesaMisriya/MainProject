# RouteWise v1 Audit — Existing Recommendation Formula

**Task:** Phase 0 — Task 0.1 (Read-Only v1 Audit)  
**Source Verified:**
- [recommendation_engine.py](file:///C:/Users/Admin/Desktop/MainPro/MainProject/backend/app/services/recommendation_engine.py) (`ExploreWeights` L10–L20; `bayesian_rating_score` L40–L53; `_dietary_and_budget_bonus` L185–L218; `score_explore_candidates` L249–L403; `score_route_candidates` L405–L549)
- [ranking_service.py](file:///C:/Users/Admin/Desktop/MainPro/MainProject/backend/app/services/ranking_service.py) (`RankingService.rank` L9–L49)
- [recommendations.py](file:///C:/Users/Admin/Desktop/MainPro/MainProject/backend/app/api/v1/recommendations.py) (`_load_user_context` L37–L89)

---

## 1. Verified v1 Equation (`[EXISTING-V1]`)

v1 does **not** use the 4-factor plan formula (`0.35P + 0.30D + 0.20Q + 0.15C`) and does **not** separate base travel suitability from personalisation. It computes a 7-factor weighted sum plus an un-weighted additive `diet_bonus`, clamped to $[0, 1]$ and rounded to 4 decimals:

$$S_{\text{v1}}(p) = \operatorname{clip}\!\Bigl(0.28\,f_{\text{pref}} + 0.26\,f_{\text{dist}} + 0.08\,f_{\text{qual}} + 0.08\,f_{\text{open}} + 0.12\,f_{\text{ctx}} + 0.08\,f_{\text{nov}} + 0.10\,f_{\text{aff}} + b_{\text{diet}},\; 0,\; 1\Bigr)$$

---

## 2. Factor-by-Factor Code Verification

| Factor | Weight | Range | Direction | Exact Code Calculation |
|---|---:|---|---|---|
| `preference` ($f_{\text{pref}}$) | `0.28` | $\{0.25, 1.0\}$ | Higher = better | `1.0` if category matches `focus_category`, `trip_purpose`, or `preferences.categories` (defaults to `DEFAULT_CATEGORIES` when empty); else `0.25`. |
| `distance` / `route_convenience` ($f_{\text{dist}}$) | `0.26` | $[0.0, 1.0]$ | Higher = closer / less detour | **Explore:** $\operatorname{clip}(1 - d_{\text{gps}}/\max(250, R), 0, 1)$, neutral `0.5` if missing.<br>**Route:** $f_{\text{detour}} = \operatorname{clip}(1 - \Delta t/\max(1, \Delta t_{\max}), 0, 1)$ if routed detour exists, else $\operatorname{clip}(1 - d_\perp/3000, 0, 1)$, else `0.5`; blended as $0.55\,\operatorname{clip}(1 - d_{\text{gps}}/R_{\text{pref}}, 0, 1) + 0.45\,f_{\text{detour}}$. *(Logged breakdown reports raw `detour_val`, not blended `route_convenience`.)* |
| `quality` ($f_{\text{qual}}$) | `0.08` | $[0.0, 1.0]$ | Higher = better | `0.5` if `rating is None`; else $\operatorname{clip}\bigl(\frac{1}{5}(\frac{v}{v+25}r + \frac{25}{v+25}\cdot 3.8), 0, 1\bigr)$ with $v = \max(0, \text{review\_count} \text{ or } 0)$. *(Bug: `votes=None` treated as `0`, yielding `0.76` instead of `0.50`; divides by `5.0` instead of `(r̃-1)/4`.)* |
| `opening` ($f_{\text{open}}$) | `0.08` | $\{0.1, 0.5, 1.0\}$ | Higher = better | `1.0` if `open_now is True`, `0.1` if `False`, `0.5` if `None`. (`False` is NOT hard-filtered.) |
| `time_context` ($f_{\text{ctx}}$) | `0.12` | Explore: $\{0.5, 1.0\}$<br>Route: $\{0.55, 1.0\}$ | Higher = better | Hardcoded `local_hour` category buckets (`6–10`, `11–14`, `15–18`, `19–21`, `22–5`) or `CONTEXT_PRESET_CATEGORIES` (Explore only). GPS heading is NOT used. |
| `novelty` ($f_{\text{nov}}$) | `0.08` | $\{0.25, 1.0\}$ | Higher = unseen | `0.25` if `place_id in previously_shown_ids`; else `1.0` (no exponential time decay). |
| `feedback_affinity` ($f_{\text{aff}}$) | `0.10` | $[0.1, 0.9]$ | Higher = better | $\operatorname{clip}(0.5 + a_{\text{cat}}, 0, 1)$ where $a_{\text{cat}} \in [-0.4, +0.4]$ accumulates `+0.12` per `saved|visited|selected` and `-0.10` per `dismissed|irrelevant` across all DB feedback rows with **no recency decay, no deduplication, and no contribution caps**. |
| `diet_bonus` ($b_{\text{diet}}$) | Additive (`+1.0`) | $[0.0, 0.18]$ | Higher = better | `+0.12` for dietary substring match in `place.name`/`categories` *(misses `place.dietary_tags`!)* + `+0.06` for matching `price_level`, added outside the 1.0 weight sum before clamping. |

---

## 3. Filtering, Sorting & Diversity in v1

- **Inline Filters:** Category match, `distance_meters <= max_radius`, verified budget ceiling (`_satisfies_budget`), and dietary contradiction exclusion (`_filter_by_dietary_and_budget`). **Missing hard filters:** `max_detour_minutes` and `open_now == False` are not hard-excluded; rejected candidates and reasons are not returned.
- **Sorting (`RankingService.rank`):** Drops `dismissed_place_ids`, sorts by `(-item.score, distance_meters_or_inf, item.place.place_id)`, then partitions into a primary diversity band (`max_per_category_in_top = 3` when `focus_category is None`) + overflow.

---

## 4. Why v1 Formula Cannot Be Reused in v2

1. Conflates travel suitability and un-decayed feedback (`feedback_affinity` baked into base score, breaking the v2 `personalisation_enabled = false => S = B` invariant).
2. Additive `diet_bonus` breaks convex `[0, 1]` normalisation.
3. Applies identical weights to Fuel Stations, Rest Stops, Restaurants, and Tourist Attractions.
4. Has no cosine similarity $I$, no confidence-scaled $\alpha$, no completeness $\kappa$ / evidence confidence $EC$, and no Best-POI winner-margin selection gate.
5. Canonical v2 design is defined in [ROUTEWISE_ALGORITHMS_AND_EQUATIONS.md](file:///C:/Users/Admin/Desktop/MainPro/MainProject/docs/architecture/ROUTEWISE_ALGORITHMS_AND_EQUATIONS.md) (`ALG-1`–`ALG-5`).

