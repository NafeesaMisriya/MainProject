# RouteWise Production Deployment Guide (Oracle Cloud Always Free VM + Neon PostgreSQL + Firebase Spark)

This guide deploys the existing FastAPI backend (`app.main:app`) on an Oracle Cloud Always Free Ubuntu 22.04/24.04 VM behind Nginx + Let's Encrypt HTTPS, backed by Neon PostgreSQL and Firebase Spark Authentication.

---

## 1. Prerequisites
- **Oracle Cloud Always Free Ubuntu VM** (Ampere ARM or AMD Micro) with a public IP and an A-record DNS entry (e.g., `api.example.com`).
- **Oracle VCN Security List** allowing inbound TCP `80` and `443` (keep `8000` closed publicly — Uvicorn binds only to `127.0.0.1:8000`).
- **Neon PostgreSQL** project + database connection string (`?sslmode=require`).
- **Firebase Spark** project with Google Sign-In enabled (see [firebase-spark-setup.md](firebase-spark-setup.md)).
- Free-tier **Geoapify** and **OpenRouteService** API keys.

---

## 2. Server Setup on Oracle Ubuntu VM

```bash
# 1. Install system packages
sudo apt-get update
sudo apt-get install -y python3 python3-venv python3-pip nginx certbot python3-certbot-nginx git ufw

# 2. Configure host firewall
sudo ufw allow OpenSSH
sudo ufw allow 'Nginx Full'
sudo ufw --force enable

# 3. Create dedicated non-root service user
sudo useradd --system --create-home --shell /usr/sbin/nologin routewise
sudo mkdir -p /opt/routewise /etc/routewise /var/www/certbot
sudo chown -R routewise:routewise /opt/routewise

# 4. Clone repository and create Python virtual environment
sudo -u routewise git clone <YOUR_REPO_URL> /opt/routewise
cd /opt/routewise/backend
sudo -u routewise python3 -m venv .venv
sudo -u routewise .venv/bin/pip install --upgrade pip
sudo -u routewise .venv/bin/pip install -r requirements.txt
```

---

## 3. Secure Environment Configuration

```bash
sudo cp /opt/routewise/deploy/oracle-vm/.env.production.example /etc/routewise/backend.env
sudo chown routewise:routewise /etc/routewise/backend.env
sudo chmod 600 /etc/routewise/backend.env
sudo nano /etc/routewise/backend.env
```

Fill in:
- `DATABASE_URL` (Neon connection string with `sslmode=require`)
- `GEOAPIFY_API_KEY`, `ORS_API_KEY`
- `FIREBASE_PROJECT_ID`
- `CORS_ALLOWED_ORIGINS` (your HTTPS domain)
- Ensure `APP_ENV=production`, `DEBUG=false`, `ENABLE_OVERPASS_DEV_FALLBACK=false`, `ALLOW_DEBUG_QUOTA_OVERRIDE=false`.

---

## 4. Run Alembic Migrations on Fresh Neon PostgreSQL

```bash
cd /opt/routewise/backend
sudo -u routewise bash -c 'set -a && source /etc/routewise/backend.env && set +a && .venv/bin/alembic upgrade head'
```

Verify current revision:
```bash
sudo -u routewise bash -c 'set -a && source /etc/routewise/backend.env && set +a && .venv/bin/alembic current'
```

---

## 5. Install & Start systemd Service

```bash
sudo cp /opt/routewise/deploy/oracle-vm/routewise-backend.service /etc/systemd/system/routewise-backend.service
sudo systemctl daemon-reload
sudo systemctl enable --now routewise-backend
sudo systemctl status routewise-backend
```

Verify local loopback health before enabling Nginx:
```bash
curl -sS http://127.0.0.1:8000/api/v1/health | python3 -m json.tool
```
Confirm `"status": "ok"`, `"database": "ok"`, `"environment": "production"`, and all `flags` are `false`.

---

## 6. Configure Nginx & HTTPS (Let's Encrypt)

```bash
sudo cp /opt/routewise/deploy/oracle-vm/nginx-routewise.conf /etc/nginx/sites-available/routewise
sudo sed -i 's/api.example.com/YOUR_REAL_DOMAIN/g' /etc/nginx/sites-available/routewise
sudo ln -sf /etc/nginx/sites-available/routewise /etc/nginx/sites-enabled/routewise
sudo rm -f /etc/nginx/sites-enabled/default
sudo nginx -t
sudo systemctl reload nginx

# Obtain and auto-renew TLS certificate
sudo certbot --nginx -d YOUR_REAL_DOMAIN --redirect --agree-tos -m YOUR_EMAIL
sudo systemctl status certbot.timer
```

---

## 7. Production Health & Auth Verification

1. **HTTPS Health Check:**
   ```bash
   curl -fsS https://YOUR_REAL_DOMAIN/api/v1/health | python3 -m json.tool
   ```
   Expected: HTTP `200`, `"status": "ok"`, `"database": "ok"`, `"environment": "production"`, no leaked secrets.
2. **Guest Mode Check:**
   ```bash
   curl -fsS https://YOUR_REAL_DOMAIN/api/v1/account/me -H "X-RouteWise-Client-Id: smoke-guest"
   ```
   Expected: HTTP `200`, `"tier": "guest"`, `"is_authenticated": false`.
3. **Invalid Bearer Rejection Check:**
   ```bash
   curl -i https://YOUR_REAL_DOMAIN/api/v1/account/me -H "Authorization: Bearer invalid.token.here"
   ```
   Expected: HTTP `401 Unauthorized`.

---

## 8. Building the Production Flutter Android App

Local/emulator development continues to use `http://10.0.2.2:8000` automatically with `flutter run` (no flags needed).

Production release builds **enforce** an HTTPS non-local `API_BASE_URL` (the app rejects `localhost`, `127.0.0.1`, `10.0.2.2`, `0.0.0.0`, or cleartext `http://` in release/production mode):

```powershell
cd mobile
flutter build apk --release `
  --dart-define=APP_ENV=production `
  --dart-define=API_BASE_URL=https://YOUR_REAL_DOMAIN
```

Or for an Android App Bundle (`.aab`):
```powershell
flutter build appbundle --release `
  --dart-define=APP_ENV=production `
  --dart-define=API_BASE_URL=https://YOUR_REAL_DOMAIN
```

