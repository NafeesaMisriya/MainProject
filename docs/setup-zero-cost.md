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

## 6. Mobile App Setup & Run (Flutter Android — Phase 1)

- **Verified Toolchain:** Flutter `3.50.2` (Dart `3.14.2`), Android SDK `36.0.0`, Gradle `9.5.0`, AGP `9.3.1`, Kotlin `2.4.20`, Android Studio bundled OpenJDK `25.0.4.1` (Gradle 9.1+ supports Java 25 natively).
- **Zero-Cost Mapping Stack:** `maplibre_gl: 0.28.1` + OpenFreeMap (`https://tiles.openfreemap.org/styles/liberty`, no API key, no billing card).
- **Default Backend Base URL (Android Emulator):** `http://10.0.2.2:8000` (configurable via `--dart-define=API_BASE_URL=...`).

### Run on Android Emulator (`emulator-5554`)

1. Start the FastAPI backend in Terminal 1:
   ```powershell
   cd backend
   .\run_local.ps1
   ```
2. Run the Flutter app in Terminal 2:
   ```powershell
   cd mobile
   flutter pub get
   flutter run -d emulator-5554
   ```
3. Override configuration if needed (e.g., physical USB phone with `adb reverse tcp:8000 tcp:8000`):
   ```powershell
   adb reverse tcp:8000 tcp:8000
   flutter run --dart-define=API_BASE_URL=http://127.0.0.1:8000
   ```

### Format, Analyze, Test & Build Debug APK

```powershell
cd mobile
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
flutter build apk --debug
```

## 7. Security & Git Hygiene Checklist

- [.gitignore](file:///c:/Users/Admin/Desktop/MainPro/MainProject/.gitignore) excludes `.env`, `backend/.env`, `.venv/`, `*.db`, `*.sqlite*`, keystores, and Firebase credentials.
- Never commit `backend/.env` or print API keys in terminal logs.
- Developer quota override (`X-RouteWise-Debug-Quota-Override: true`) is honored **only** when `APP_ENV=development`, `DEBUG=true`, and `ALLOW_DEBUG_QUOTA_OVERRIDE=true`.

