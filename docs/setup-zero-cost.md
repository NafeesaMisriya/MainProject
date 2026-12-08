# RouteWise Zero-Cost Setup & Run Guide (Windows)

This guide covers running and testing the RouteWise backend with **zero billing cards** and **zero paid accounts**. Phase 1 starts cleanly even with **no Geoapify or OpenRouteService API keys**.

## 1. Prerequisites

- **Python `3.13.2`** (`python --version`)
- **Git** (`git --version`)
- *(For mobile phases after `flutter doctor` is clean)*: Flutter SDK, Android Studio / Android SDK, JDK 21, and an Android device or emulator.

## 2. One-Command Local Backend Launch

From the repository root:

```powershell
cd backend
.\run_local.ps1
```

What [run_local.ps1](file:///c:/Users/Admin/Desktop/MainPro/MainProject/backend/run_local.ps1) does automatically:
1. Creates `backend\.venv` if missing.
2. Installs pinned Python `3.13.2` dependencies from [requirements.txt](file:///c:/Users/Admin/Desktop/MainPro/MainProject/backend/requirements.txt).
3. Copies [backend/.env.example](file:///c:/Users/Admin/Desktop/MainPro/MainProject/backend/.env.example) to `backend/.env` if `backend/.env` does not exist (never overwrites existing keys and never prints secrets).
4. Runs Alembic database migrations (`alembic upgrade head`).
5. Launches FastAPI with Uvicorn on `http://127.0.0.1:8000`.

Verify health in another terminal or browser:

```powershell
Invoke-RestMethod http://127.0.0.1:8000/api/v1/health
```

## 3. Running With Zero API Keys vs. Optional Free Keys

- **Zero-Key Mode (Phase 1 default):** Leave `GEOAPIFY_API_KEY=` and `ORS_API_KEY=` blank in `backend/.env`. FastAPI starts normally, SQLite + Alembic initialize, `/api/v1/health` reports `"status": "ok"` with `"api_key_configured": false`, and `PLACES_PROVIDER=local_fixture` / `ROUTING_PROVIDER=local_fixture` / `GEOCODING_PROVIDER=local_fixture` can be used for offline fixture testing.
- **Optional Card-Free Live Providers (for Phases 3–4 & Demo A/B):**
  - **Geoapify** (Places + Geocoding): free 3,000 credits/day, no card (`https://www.geoapify.com/`). Set `GEOAPIFY_API_KEY` in `backend/.env`.
  - **OpenRouteService** (Routing + steps): free ~2,000 directions/day, no card (`https://openrouteservice.org/`). Set `ORS_API_KEY` in `backend/.env`.
- **Forbidden / Disabled by Default:**
  - `ENABLE_OVERPASS_DEV_FALLBACK=false` (strictly dev-only; blocked whenever `APP_ENV != "development"`).
  - `ENABLE_GOOGLE_ADAPTER=false` (disabled by default; requires billing card & explicit approval).

## 4. Database Migrations (Alembic Only — No `create_all()`)

Schema changes are always managed through Alembic in [backend/migrations/](file:///c:/Users/Admin/Desktop/MainPro/MainProject/backend/migrations/env.py):

```powershell
cd backend
.\.venv\Scripts\alembic.exe upgrade head
```

## 5. Linting & Automated Tests

```powershell
cd backend
.\.venv\Scripts\ruff.exe check app tests migrations
.\.venv\Scripts\pytest.exe -v
```

## 6. USB Android Device Connection (Once Mobile Is Ready)

Forward the laptop's FastAPI port to a USB-connected Android device:

```powershell
adb reverse tcp:8000 tcp:8000
```

## 7. Security & Git Hygiene Checklist

- [.gitignore](file:///c:/Users/Admin/Desktop/MainPro/MainProject/.gitignore) excludes `.env`, `backend/.env`, `.venv/`, `*.db`, `*.sqlite*`, keystores, and Firebase credentials.
- Never commit `backend/.env` or print API keys in terminal logs.
- Developer quota override (`X-RouteWise-Debug-Quota-Override: true`) is honored **only** when `APP_ENV=development`, `DEBUG=true`, and `ALLOW_DEBUG_QUOTA_OVERRIDE=true`.
