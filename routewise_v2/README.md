# RouteWise v2 (Google Maps Platform Edition)

Clean v2 rebuild of **RouteWise** — an Android-first, context-aware, voice-first, interest-aware travel assistant built with **Flutter / Riverpod**, **FastAPI / SQLAlchemy / PostgreSQL (Neon)**, and **Google Maps Platform** (`Maps SDK for Android`, `Places API (New)`, `Routes API`).

> The root-level v1 `backend/` and `mobile/` folders are read-only references and are never modified by v2 work.

## Structure

- `backend/` — FastAPI modular monolith (`Python 3.13`, `Pydantic`, `SQLAlchemy 2`, `Alembic`, `Pytest`, `Ruff`)
- `mobile/` — Flutter Android application (`Flutter 3.50.2`, `Dart 3.14.2`, `Riverpod`, `Dio`)
- `scripts/` — Reproducible local verification tooling (`verify_all.ps1`)
- `docs/` — v2-specific documentation index (canonical architecture & audit docs live in `../docs/`)

## Local Secret Placement (Never Commit!)

1. **Backend Google Maps key & DB settings:** Copy `backend/.env.example` to `backend/.env` and set `GOOGLE_MAPS_BACKEND_API_KEY`.
2. **Android Maps SDK key:** Add `GOOGLE_MAPS_ANDROID_API_KEY=<your-key>` to `mobile/android/local.properties` (gitignored).

## Verification Commands (Windows PowerShell)

Run the full v2 verification suite (backend Ruff/Pytest/Alembic + mobile format/analyze/test + secret & v1-isolation guardrails):

```powershell
.\routewise_v2\scripts\verify_all.ps1
```

Or run individual checks:

```powershell
# Backend (inside routewise_v2/backend)
.\.venv\Scripts\python.exe -m ruff check .
.\.venv\Scripts\python.exe -m ruff format --check .
.\.venv\Scripts\python.exe -m pytest -q

# Start backend locally (development SQLite by default)
.\.venv\Scripts\python.exe -m uvicorn app.main:app --host 127.0.0.1 --port 8000 --reload

# Mobile (inside routewise_v2/mobile)
$env:NO_PROXY = "127.0.0.1,localhost"
flutter pub get --offline
dart format --output=none --set-exit-if-changed lib test
flutter analyze --no-pub
flutter test --no-pub
```
