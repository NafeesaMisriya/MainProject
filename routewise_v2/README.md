# RouteWise v2 (Google Maps Platform Edition)

Clean v2 rebuild of **RouteWise** — an Android-first, context-aware, voice-first, interest-aware travel assistant built with **Flutter / Riverpod**, **FastAPI / SQLAlchemy / PostgreSQL (Neon)**, and **Google Maps Platform** (`Maps SDK for Android`, `Places API (New)`, `Routes API`).

> The root-level v1 `backend/` and `mobile/` folders are read-only references and are never modified by v2 work.

## Structure

- `backend/` — FastAPI modular monolith (`Python 3.13`, `Pydantic`, `SQLAlchemy 2`, `Alembic`, `Pytest`, `Ruff`)
- `mobile/` — Flutter Android application (`Flutter 3.50.2`, `Dart 3.14.2`)
- `docs/` — v2-specific documentation index (architecture & audit docs live in `../docs/`)

## Local Secret Placement (Never Commit!)

1. **Backend Google Maps key & DB settings:** Copy `backend/.env.example` to `backend/.env` and set `GOOGLE_MAPS_BACKEND_API_KEY`.
2. **Android Maps SDK key:** Add `GOOGLE_MAPS_ANDROID_API_KEY=<your-key>` to `mobile/android/local.properties` (gitignored).

