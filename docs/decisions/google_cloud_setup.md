# RouteWise v2 — Google Cloud Project, Billing & API Security Setup Checklist

**Document ID:** `google_cloud_setup`  
**Phase / Task:** Phase 1 — Task 1.1  
**Date Checked:** `2026-12-19`  
**Owner:** Human team creates and configures the Google Cloud project, billing account, API keys, and quotas directly in Google Cloud Console. **Never paste payment details, billing IDs, or API keys into chat, Git, logs, or documentation.**

---

## 1. Billing & Free Threshold Verification (Checked `2026-12-19`)

- **Target Policy:** Zero actual Google Maps Platform expenditure during development and academic demonstration. This is an **operational cost target enforced by quotas and budgets**, not a guarantee from Google that a billing-linked account cannot incur charges (Rule R20).
- **Published India Monthly Free Usage Thresholds (re-verify on your Google Cloud Billing page when creating the account):**

| Google Maps Platform SKU Tier | Published India Monthly Free Allowance (Per SKU, Non-Pooling) | Global Baseline (If Non-India Billing) | Important Billing Rule |
|---|---:|---:|---|
| **Essentials** | **70,000** billable events / month | 10,000 / month | Applies per individual SKU; unused events do NOT pool across SKUs |
| **Pro** | **35,000** billable events / month | 5,000 / month | Applies per individual SKU; resets on the 1st of each calendar month |
| **Enterprise** | **7,000** billable events / month | 1,000 / month | Billed from call #1 over threshold; highest field in `X-Goog-FieldMask` sets SKU |

> **Critical Reminder:** Google Cloud **Billing Budgets & Alerts** send email notifications ONLY — they **do NOT stop API calls or cap charges**. Real spending protection requires **Google Cloud Console per-API daily quotas** PLUS RouteWise's **PostgreSQL-persisted backend usage ledger** (Phase 4.3).

---

## 2. Step-by-Step Google Cloud Console Setup Checklist (Human Action)

### Step 1 — Create Dedicated Project & Link India Billing Account
- [ ] Open [Google Cloud Console](https://console.cloud.google.com/).
- [ ] Create a dedicated project for v2 (e.g. `routewise-v2`) — keep it separate from unrelated projects.
- [ ] Open **Billing -> Account Management / Link a billing account**, attach your billing account, and verify:
  - [ ] Billing country is **India** (confirming eligibility for India Google Maps Platform pricing & free thresholds).
  - [ ] Record the date verified in Section 6 below.

### Step 2 — Enable ONLY the 3 Approved Initial APIs
Open **APIs & Services -> Library** and enable **ONLY**:
- [ ] **Maps SDK for Android**
- [ ] **Places API (New)** *(verify it says `(New)` — do NOT enable legacy `Places API`)*
- [ ] **Routes API** *(do NOT enable legacy `Directions API` or legacy `Distance Matrix API`)*

**Explicitly Keep DISABLED Until Separately Approved:**
- [ ] **Navigation SDK for Android** — MUST remain **DISABLED** until Task 1.4 POC is explicitly approved.
- [ ] Do not enable unrelated Google Cloud APIs.

### Step 3 — Create Separate Restricted API Keys (Rule R19 / Plan Sec. 3.3)
Open **APIs & Services -> Credentials -> Create Credentials -> API key** and create **three** separated keys (or minimum two: Android + Backend, plus an optional lower-quota Local Dev key):

| Key Name (In Console) | Local Env / File Target (Gitignored) | Application Restriction | API Restriction (Strict Allow-List) |
|---|---|---|---|
| `routewise-v2-android-maps` | `routewise_v2/mobile/android/local.properties` (`GOOGLE_MAPS_ANDROID_API_KEY`) | **Android apps:** Package `com.routewise.routewise` + Debug SHA-1 (and Release SHA-1 later) | **Maps SDK for Android ONLY** |
| `routewise-v2-backend-prod` | Render Env Var (`GOOGLE_MAPS_BACKEND_API_KEY`) | Server-side restriction appropriate to host (never in Flutter/APK) | **Places API (New)** and **Routes API ONLY** |
| `routewise-v2-backend-dev` *(recommended)* | `routewise_v2/backend/.env` (`GOOGLE_MAPS_BACKEND_API_KEY`) | Lower dev quotas; local development & approved live probes only | **Places API (New)** and **Routes API ONLY** |

#### PowerShell Commands to Retrieve Your Android Signing SHA-1 Fingerprints (Local Only)
```powershell
# Debug keystore SHA-1 (used during development & emulator/USB debug builds)
keytool -list -v -keystore "$env:USERPROFILE\.android\debug.keystore" -alias androiddebugkey -storepass android -keypass android | Select-String "SHA1:"

# Release keystore SHA-1 (only when configuring release builds later; use your keystore path & alias)
# keytool -list -v -keystore "<path-to-release-keystore.jks>" -alias "<key-alias>" | Select-String "SHA1:"
```

- [ ] Confirm **zero** unrestricted API keys exist in the project.
- [ ] Confirm `GOOGLE_MAPS_BACKEND_API_KEY` is **never** placed in Flutter Dart files, `AndroidManifest.xml`, or any tracked file.

### Step 4 — Configure Conservative Daily Quotas in Google Cloud Console (Hard Ceiling)
Open **APIs & Services -> Enabled APIs & services** -> select each API -> **Quotas & System Limits**:
- [ ] Set **per-minute** and **daily** request ceilings safely below `1/30` of the applicable monthly free threshold (leaving a wide safety margin for spikes and Route Matrix multi-element multiplication!).
- [ ] Exact per-method daily quota numbers will be finalized and approved in **Task 1.2 (`docs/decisions/google_maps_api_matrix.md`)** before Task 1.3 live probes run.
  - *Initial development-safety guideline (human-configurable):*
    - Maps SDK for Android: conservative daily load limit (e.g. `500–1,000` / day during dev)
    - Places API (New): strict low daily limit on Text/Nearby/Details methods (e.g. `100–200` / day during dev)
    - Routes API (`computeRoutes` & `computeRouteMatrix`): strict low daily limit (e.g. `100–200` / day during dev, remembering matrix charges **per origin×destination element**)

### Step 5 — Configure Billing Budgets & Alerts (Early Warning Layer)
Open **Billing -> Budgets & alerts -> Create Budget**:
- [ ] Scope: `routewise-v2` project, all Google Maps Platform services.
- [ ] Target amount: e.g. `₹500` (or `₹100`) with alert thresholds at **10%, 25%, 50%, 90%, 100%** of actual **and** forecasted spend.
- [ ] Email notifications enabled for all 3 team members.

---

## 3. Existing Companion Accounts (Safe Reuse Plan for v2)

| Service | Reuse Strategy for `routewise_v2/` | Isolation Rule |
|---|---|---|
| **Neon PostgreSQL** | Create a **new separate database** (e.g. `routewise_v2`) inside the existing Neon project | Never share tables or run v2 Alembic migrations on v1's live database |
| **Firebase Spark Auth** | Reuse existing Firebase Spark project (`FIREBASE_PROJECT_ID`, Google Sign-In only) | Keep `google-services.json` gitignored; never enable paid Phone OTP |
| **Render Hosting** | Evaluate in Phase 13 only after local + physical verification passes | Never modify or overwrite the live v1 Render service during v2 development |

---

## 4. Hard Controls vs Alert-Only Controls (Summary for Team Review)

| Control Mechanism | Hard Stop or Alert Only? | Where Enforced |
|---|---|---|
| **Google Cloud Billing Budget Alerts** | **Alert ONLY** (does NOT block requests or stop billing) | Google Cloud Billing |
| **Google Cloud API Quotas (per service/method/day)** | **Hard request ceiling** (returns `429` once daily quota hit) | Google Cloud Console |
| **RouteWise `provider_usage_ledger` (PostgreSQL)** | **Hard application stop** (blocks optional discovery & matrix calls before monthly/daily caps; survives Render restarts) | `routewise_v2/backend` (Phase 4.3) |
| **Named `X-Goog-FieldMask` Profiles** | **Preventive SKU guard** (prevents accidental Enterprise/wildcard `*` billing) | `routewise_v2/backend/app/providers/google_maps/field_masks.py` (Phase 4.1) |

---

## 5. Secrets Hygiene Checklist

- [ ] `.gitignore` in `routewise_v2/` ignores `.env`, `.env.*`, `local.properties`, `key.properties`, `*.jks`, `*.keystore`, and `google-services.json`.
- [ ] Automated tests use mocks/fixtures exclusively (`Rule R23` — zero live Google calls in `pytest` or `flutter test`).
- [ ] Backend structured logger redacts `X-Goog-Api-Key`, `Authorization`, tokens, and query secrets.

---

## 6. Human Completion Sign-Off Record (Fill In Locally — NO Keys!)

- **Project created (`routewise-v2`):** `[ ] Pending human console action`
- **India billing verified on date:** `2026-12-19 (published rates checked; confirm in your Billing console)`
- **3 APIs enabled (Maps SDK Android, Places API New, Routes API); Navigation SDK disabled:** `[ ] Pending human console action`
- **Restricted Android & Backend keys created:** `[ ] Pending human console action`
- **Console daily quotas & billing alerts configured:** `[ ] Pending human console action`
