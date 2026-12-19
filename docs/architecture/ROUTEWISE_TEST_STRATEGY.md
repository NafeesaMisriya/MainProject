# RouteWise v2 — Testing, Evaluation & Verification Strategy

**Document ID:** `ROUTEWISE_TEST_STRATEGY`  
**Phase / Task:** Phase 0 — Task 0.2 (`[NEW-V2]` Specification — Not Yet Implemented)  
**Dev OS:** Windows / PowerShell

---

## 1. Standard Verification Commands (Run After Every Applicable Task)

### Backend (`routewise_v2/backend`, venv activated)
```powershell
ruff check .
ruff format --check .
pytest -q
pytest -q tests/<specific_test_file>.py
alembic upgrade head
```

### Flutter (`routewise_v2/mobile`)
```powershell
dart format --output=none --set-exit-if-changed .
flutter analyze
flutter test
flutter build apk --debug
```

> **Rule R23 (Zero Paid Calls in Automated Tests):** All unit, integration, and CI tests MUST use mocks and frozen JSON fixtures for Google Places API (New), Google Routes API, and OAuth connectors. Live Google probes run **only** during explicitly approved Phase 1 / Phase 4 verification steps with minimal bounded requests.

---

## 2. Automated Test Pyramid (`[NEW-V2]`)

### 2.1 Unit Tests
- **Google Provider Layer (Mocked):** Request payloads, explicit `X-Goog-FieldMask` headers (asserting `*` is rejected), response normalisation (`None` preserved for missing fields), SKU & matrix-element usage ledger accounting, and error mapping (429, unreachable matrix pair, timeout).
- **Geometry & Detour:** Haversine (with `asin` domain clamping), local planar polyline projection on sparse/curved segments, passed-place check (moving vs stationary), exact insertion detour $\Delta t(p)$, and cheapest-insertion ordering.
- **Eligibility & Ranking (Core Invariants `I-1`–`I-6`):**
  - Property-style adversarial test asserting **0 constraint violations** (high cosine similarity $I = 1.0$ NEVER rescues a candidate exceeding `max_detour`, closed at ETA, over budget, strict-diet incompatible, or suppressed).
  - Exact personalisation-off test asserting `personalisation_enabled = False => alpha = 0, beta_eff = 0, S == B`.
  - Empty profile test (`fallback_used = False`, `S == B`) vs profile load exception (`fallback_used = True`, `S == B`).
  - Category-strategy weight-sum test (`sum(weights) == 1.00` for all 8 strategies; Fuel `α_max = 0`).
  - Determinism test (byte-identical ordering across repeated runs, including tie-breaks on `S`, `B`, `κ`, null detours, and `place_id`).
  - Single-candidate `n = 1` softmax guard, mode-aware `κ` (Explore `/3` vs Destination `/4`), and `ANNOUNCE_CONFIDENT` / `ANNOUNCE_CAUTIOUS` / `LIST_ONLY` / `NONE` decision boundaries.
- **Personalisation & Privacy:** Taxonomy alias resolution (`adventure/waterfalls -> nature/waterfalls`), `unmapped` named POI retention, Noisy-OR decay, `dedupe_key` and `n_cap = 3/30 d` anti-inflation, single skip != dislike, `5+` skips weak negative, sensitive-trait deny-list rejection (Rule R15), SSRF URL blocker, and zip-bomb upload guard.
- **Voice:** Closed typed-intent parsing, entity extraction, deictic follow-up TTL, confirmation enforcement for consequential actions (R12), silence != consent, low-confidence rejection, and TTS priority queue ordering (`Nav > Rec`).
- **Journey:** Multi-stop insertion, completion vs skip distinction, `original_destination` immutability (`I-3`), and atomic rollback on mocked routing failure.

### 2.2 Integration Tests (FastAPI + Test PostgreSQL / SQLite)
- Authenticated user isolation (User A cannot read/mutate User B's interests, consents, or journeys).
- Reversible Alembic `upgrade head` and `downgrade` tests.
- End-to-end deletion test verifying `DELETE /v1/interests/data` and `DELETE /v1/account/me` remove DB rows AND invalidate caches.
- Independent Failure Matrix tests (Plan Task 13.2): Google Places quota reached, Routes API down, Matrix element failure, profile DB error, social import failure, STT failure, reroute failure, backend unreachable.

### 2.3 Flutter Widget & State Tests
- Loading, empty, and error states for Home/Explore, Navigation, Route Preview, My Interests, Connect Accounts, Recommendations, and Privacy & Settings.
- Explicit confirmation dialog/prompt verification before adding/removing stops or clearing destinations.
- Android `ACTION_SEND` share-intent cold-start and warm-start routing tests (Phase 12).

---

## 3. Offline Recommendation Evaluation Harness (Phase 8.9)

Over frozen candidate pools with team-graded relevance labels (`0..3`) and **Profiles A–D** (plus a held-out profile to guard against overfitting):

| Metric | Target / Acceptance Gate |
|---|---|
| **Constraint Violations** | **Exactly `0`** across all adversarial & profile runs |
| **Determinism** | 100% byte-identical output for identical inputs + `config_version` |
| **Precision@1, Precision@5, Recall@5, NDCG@5, MRR** | Recorded side-by-side for Standard ($B$) vs Personalised ($S$); Profiles A–D must produce distinct, expected orderings over identical eligible sets with higher NDCG@5 against profile labels |
| **Kendall $\tau$** | Quantifies ranking shift magnitude vs standard order |
| **Diversity, Fallback Rate, p50/p95 Latency** | Logged per `config_version`; ranking overhead in milliseconds |

---

## 4. Physical Android Device Verification Matrix (Phase 13)

Automated tests never substitute for real-device checks. Before release approval, verify on a physical Android phone:
1. Foreground location permissions, GPS recovery, and movement/speed accuracy on real roads.
2. Google Maps SDK (`google_maps_flutter`) rendering, camera movement, markers, and polylines + visible usage in Google Cloud Console.
3. Real Kerala route calculation, Search Along Route, and exact detour verification.
4. Push-to-talk STT across road noise/accents, TTS navigation-priority preemption, and proactive announcements (measuring false-announcement rate).
5. Multi-stop confirmation, stopover arrival/completion, reroute recovery, `original_destination` preservation, Android `ACTION_SEND` share sheet, lifecycle background/foreground transitions, and battery impact.
6. Final Google Cloud Billing SKU report confirming zero unintended expenditure.

