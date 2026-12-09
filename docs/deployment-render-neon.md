# RouteWise Production Deployment Guide (Render Free Web Service + Neon Free PostgreSQL + Firebase Spark)

This guide deploys the RouteWise FastAPI backend (`backend/app/main.py`) on a **Render Free Web Service** connected to **Neon Free PostgreSQL**, **Firebase Spark** (Google Sign-In only), and **GitHub** (source control + APK distribution).

*(The existing Oracle Cloud VM deployment files under `deploy/oracle-vm/` and `docs/deployment-oracle-neon.md` remain preserved as an alternative self-hosted option.)*

---

## 1. Prerequisites
- **GitHub repository** containing this project (`.env` and `google-services.json` remain git-ignored).
- **Neon Free PostgreSQL** project and database connection string (`?sslmode=require`).
- **Firebase Spark** project with Google Sign-In enabled (see [firebase-spark-setup.md](firebase-spark-setup.md)).
- Free-tier **Geoapify** and **OpenRouteService** API keys.
- **Render** account (Free Web Service plan — no Render PostgreSQL provisioned).

---

## 2. Step 1 — Run One-Time Alembic Migrations Against Neon PostgreSQL (Safe Manual Procedure)

> **Why manual?** Render Free Web Services do **not** support Pre-Deploy Commands. Do **not** run Alembic automatically inside app startup or across multiple workers, and **never** run destructive downgrade/reset commands against production.

Run the migration **once** from your local machine using the existing backend virtual environment (`backend/.venv`) and your Neon connection string:

### Windows PowerShell (from repo root)
```powershell
cd backend
$env:DATABASE_URL = "postgresql://NEON_USER:NEON_PASSWORD@ep-your-host.aws.neon.tech/neondb?sslmode=require"
.\.venv\Scripts\alembic.exe current
.\.venv\Scripts\alembic.exe upgrade head
.\.venv\Scripts\alembic.exe current
Remove-Item Env:DATABASE_URL
```

### Verification
- `alembic current` should report `0001_initial_schema (head)`.
- `Settings.sync_database_url` automatically normalizes both `postgres://` and `postgresql://` to `postgresql+psycopg://` (psycopg v3, preserving `?sslmode=require`).
- Local SQLite development (`backend/.env` / default `sqlite+aiosqlite:///./routewise.db`) is completely untouched because `$env:DATABASE_URL` is only set for that terminal session and removed immediately afterward.

---

## 3. Step 2 — Create the Render Free Web Service from GitHub

### Option A — Blueprint (`render.yaml`, Recommended)
1. Push this repository (including `render.yaml` at the repo root) to GitHub.
2. In the **Render Dashboard**, click **New + → Blueprint**.
3. Connect your GitHub repository and select the `main` branch.
4. Render reads `render.yaml` automatically and prompts you to enter the secret (`sync: false`) environment variables listed in Section 4.

### Option B — Manual Web Service Setup
If creating the service manually in Render Dashboard (**New + → Web Service**):
- **Runtime:** Python 3 (`PYTHON_VERSION=3.13.2`)
- **Plan:** Free
- **Root Directory:** `backend`
- **Build Command:**
  ```bash
  pip install --upgrade pip && pip install -r requirements.txt
  ```
- **Start Command:**
  ```bash
  uvicorn app.main:app --host 0.0.0.0 --port $PORT --proxy-headers --forwarded-allow-ips=*
  ```
- **Health Check Path:** `/api/v1/health`

> **Render Free Spin-Down Note:** Render Free services spin down after ~15 minutes of inactivity. The first request after idle can take 30–50 seconds to wake; RouteWise's mobile app displays a loading/retry state without crashing.

---

## 4. Required Environment Variables on Render

Set all `sync: false` secrets in **Render Dashboard → Environment** (never commit secrets to Git):

| Variable | Value / Source | Secret? |
|---|---|---|
| `PYTHON_VERSION` | `3.13.2` | No |
| `APP_ENV` | `production` | No |
| `DEBUG` | `false` | No |
| `LOG_LEVEL` | `INFO` | No |
| `DATABASE_URL` | Neon pooled/direct PostgreSQL URL (`postgresql://...?sslmode=require`) | **Yes** |
| `PLACES_PROVIDER` | `geoapify` *(never `local_fixture`)* | No |
| `ROUTING_PROVIDER` | `ors` *(never `local_fixture`)* | No |
| `GEOCODING_PROVIDER` | `geoapify` *(never `local_fixture`)* | No |
| `GEOAPIFY_API_KEY` | Your Geoapify free-tier key | **Yes** |
| `ORS_API_KEY` | Your OpenRouteService free-tier key | **Yes** |
| `FIREBASE_PROJECT_ID` | Your Firebase Spark project ID | **Yes** |
| `CORS_ALLOWED_ORIGINS` | `https://<your-service>.onrender.com` | No |
| `ENABLE_OVERPASS_DEV_FALLBACK` | `false` | No |
| `ENABLE_GOOGLE_ADAPTER` | `false` | No |
| `ALLOW_DEBUG_QUOTA_OVERRIDE` | `false` | No |
| `GEOAPIFY_DAILY_LIMIT` | `2400` | No |
| `ORS_DAILY_LIMIT` | `1600` | No |
| `ORS_PER_MINUTE_LIMIT` | `30` | No |
| `GUEST_DAILY_EXPLORE_LIMIT` | `10` | No |
| `GUEST_DAILY_ROUTE_LIMIT` | `4` | No |
| `GUEST_DAILY_SEARCH_LIMIT` | `8` | No |
| `USER_DAILY_EXPLORE_LIMIT` | `30` | No |
| `USER_DAILY_ROUTE_LIMIT` | `12` | No |
| `USER_DAILY_SEARCH_LIMIT` | `25` | No |
| `CACHE_TTL_SECONDS` | `1800` | No |
| `CACHE_MAX_ENTRIES` | `1000` | No |
| `REQUIRE_AUTH_FOR_COSTLY_ENDPOINTS` | `false` *(Guest mode remains enabled with tighter quotas)* | No |
| `PRIVACY_POLICY_VERSION` | `2026-01` | No |

---

## 5. Step 3 — Verify Production Health & Auth

Replace `<your-service>.onrender.com` with your Render HTTPS URL:

1. **Health Check (Neon DB + Provider Readiness + Flags):**
   ```bash
   curl -fsS https://<your-service>.onrender.com/api/v1/health
   ```
   Confirm:
   - `"status": "ok"`
   - `"database": "ok"`
   - `"environment": "production"`
   - `"api_key_configured": true` for `places`, `routing`, `geocoding`
   - `"overpass_dev_fallback_enabled": false`, `"google_adapter_enabled": false`, `"debug_quota_override_enabled": false`
2. **Guest Mode Check:**
   ```bash
   curl -fsS https://<your-service>.onrender.com/api/v1/account/me \
     -H "X-RouteWise-Client-Id: smoke-guest"
   ```
   Expected: HTTP `200`, `"tier": "guest"`, `"is_authenticated": false`.
3. **Firebase RS256 Token Rejection Check:**
   ```bash
   curl -i https://<your-service>.onrender.com/api/v1/account/me \
     -H "Authorization: Bearer invalid.token.here"
   ```
   Expected: HTTP `401 Unauthorized`.

---

## 6. Step 4 — Build Production Flutter Android APK & Distribute via GitHub Releases

Local/emulator development continues to use `http://10.0.2.2:8000` automatically with `flutter run`.

Production release builds **enforce** an HTTPS non-local `API_BASE_URL` (rejecting `localhost`, `127.0.0.1`, `10.0.2.2`, `0.0.0.0`, or cleartext `http://`):

```powershell
cd mobile
flutter build apk --release `
  --dart-define=APP_ENV=production `
  --dart-define=API_BASE_URL=https://<your-service>.onrender.com
```

Output APK: `mobile/build/app/outputs/flutter-apk/app-release.apk`.
Upload this APK as an asset on a **GitHub Release** (never commit APKs, `google-services.json`, or keystores into Git).

