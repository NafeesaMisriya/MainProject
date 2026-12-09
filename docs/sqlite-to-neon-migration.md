# RouteWise — SQLite to Neon PostgreSQL Migration Runbook

This runbook migrates the **existing deployed Render Web Service** from ephemeral SQLite to persistent **Neon Free PostgreSQL** while keeping the same Render service, public API URL, Firebase Spark authentication, and local SQLite development workflow.

---

## 1. Database Architecture

| Environment | Database | Driver / URL Scheme | Connection Pooling |
|---|---|---|---|
| **Local Development** | SQLite (`backend/routewise.db`) | `sqlite+aiosqlite:///./routewise.db` | Single local file (`PRAGMA foreign_keys=ON`) |
| **Production App (Render)** | Neon PostgreSQL (**Pooled** `-pooler` endpoint) | `postgresql+psycopg://...?sslmode=require` (auto-normalized from `postgresql://` or `postgres://`) | SQLAlchemy `pool_size=3`, `max_overflow=5`, `pool_pre_ping=True`, `pool_recycle=300`, `prepare_threshold=None` |
| **Alembic Migrations** | Neon PostgreSQL (**Direct** non-pooler endpoint recommended) | `postgresql+psycopg://...?sslmode=require` | `NullPool` (single-connection transactional DDL) |

- **All 9 ORM tables** (`users`, `user_preferences`, `consent_records`, `saved_places`, `recommendation_feedback`, `recommendation_impressions`, `journeys`, `journey_stops`, `usage_counters`) use UUID `String(36)` primary keys, `DateTime(timezone=True)`, `JSON`, `Boolean`, and `ON DELETE CASCADE` foreign keys — 100% PostgreSQL compatible.

---

## 2. Existing Production SQLite Findings

- **Render Free Web Services have an ephemeral local filesystem.** Any `./routewise.db` written inside a Render Free container is reset on redeploy or spin-down and is not directly accessible from a local workstation.
- The local `backend/routewise.db` file on your developer machine is **local development data only** and must **never** be automatically migrated into production Neon PostgreSQL.
- **If you have no exported production SQLite file:** proceed with a clean Neon PostgreSQL schema initialization (`alembic upgrade head`).
- **If you DO have an exported production SQLite file:** use the idempotent migration script in Section 5 below.

---

## 3. Neon Setup (Two Endpoints)

In the [Neon Console](https://console.neon.tech/):
1. Create a Free project and database (e.g., `neondb`).
2. Copy **two** connection strings (never commit or paste them into chat):
   - **Direct connection string** (no `-pooler` in hostname): use for running **Alembic migrations** (`alembic upgrade head`).
   - **Pooled connection string** (`-pooler` in hostname, `?sslmode=require`): set as `DATABASE_URL` in the **existing Render Web Service**.

---

## 4. Schema Migration Commands (One-Time, Safe)

Run from `backend/` on your local machine using the existing `backend/.venv` (never from multiple Render workers, never destructive):

```powershell
cd backend
$env:DATABASE_URL = "postgresql://NEON_USER:NEON_PASS@ep-your-direct-host.aws.neon.tech/neondb?sslmode=require"
.\.venv\Scripts\alembic.exe current
.\.venv\Scripts\alembic.exe upgrade head
.\.venv\Scripts\alembic.exe current
Remove-Item Env:DATABASE_URL
```

Expected output: `0001_initial_schema (head)`.

---

## 5. Optional Data Migration (Only If an Exported Production SQLite File Exists)

Never point `--sqlite-path` at your local dev `backend/routewise.db`. If you have a verified production SQLite export:

```powershell
cd backend
# Step A: Read-only inspection (row counts, integrity_check, foreign_key_check)
.\.venv\Scripts\python.exe scripts\migrate_sqlite_to_postgres.py --sqlite-path C:\path\to\exported_prod.db --inspect-only

# Step B: Verified backup + idempotent migration into Neon PostgreSQL
$env:DATABASE_URL = "postgresql://NEON_USER:NEON_PASS@ep-your-direct-host.aws.neon.tech/neondb?sslmode=require"
.\.venv\Scripts\python.exe scripts\migrate_sqlite_to_postgres.py --sqlite-path C:\path\to\exported_prod.db --backup-dir .\backups
Remove-Item Env:DATABASE_URL
```

The script is safe to rerun (`ON CONFLICT DO NOTHING`), preserves all primary keys/foreign keys/timestamps/JSON/booleans, and checks post-migration row counts and orphan foreign keys.

---

## 6. Backup & Restore Procedure
- **SQLite backup:** `backup_sqlite_db()` uses SQLite's online backup API (`sqlite3.Connection.backup`) and runs `PRAGMA integrity_check`. Store backups outside Git (`.gitignore` excludes `*.db` and `backups/`).
- **Neon PostgreSQL backup:** Neon provides built-in point-in-time branch snapshots on the Free tier, or run `pg_dump "$NEON_DIRECT_URL" -Fc -f routewise_neon_backup.dump` before major changes.

---

## 7. Existing Render Service Cutover Procedure (Zero New Service, Same Public URL)

1. Push the verified backend commit to GitHub (`main`).
2. Open your **existing** Render Web Service → **Environment**.
3. Update **only** `DATABASE_URL` to your **Neon Pooled connection string** (`postgresql://...?sslmode=require`).
4. Confirm existing variables remain set:
   - `APP_ENV=production`, `DEBUG=false`
   - `PLACES_PROVIDER=geoapify`, `ROUTING_PROVIDER=ors`, `GEOCODING_PROVIDER=geoapify`
   - `GEOAPIFY_API_KEY`, `ORS_API_KEY`, `FIREBASE_PROJECT_ID`, `CORS_ALLOWED_ORIGINS`
   - `ENABLE_OVERPASS_DEV_FALLBACK=false`, `ENABLE_GOOGLE_ADAPTER=false`, `ALLOW_DEBUG_QUOTA_OVERRIDE=false`
5. Click **Save Changes** (Render automatically redeploys the existing service on the same public URL).

---

## 8. Rollback Procedure

If health checks or API verification fail after cutover:
1. In the **existing** Render Web Service → **Environment**, revert `DATABASE_URL` to its previous value (or remove `DATABASE_URL` to fall back to default SQLite) and click **Save Changes** to redeploy.
2. Neon PostgreSQL data and schema remain intact for inspection without data loss.

---

## 9. Post-Cutover Verification Checklist

- [ ] `GET https://<existing-render-url>/api/v1/health` returns `200`, `"status": "ok"`, `"database": "ok"`, `"environment": "production"`.
- [ ] `GET https://<existing-render-url>/api/v1/account/me` with Guest header returns `200`, `"tier": "guest"`.
- [ ] `GET https://<existing-render-url>/api/v1/account/me` with invalid Bearer returns `401`.
- [ ] Signed-in Google user saves preferences & a saved place → trigger Render manual redeploy/restart → re-fetch preferences & saved places and confirm persistence in Neon PostgreSQL.
- [ ] Local dev (`cd backend; .\run_local.ps1`) still runs against local SQLite cleanly.

