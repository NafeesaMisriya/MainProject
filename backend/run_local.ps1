$ErrorActionPreference = "Stop"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $ScriptDir

if (-not (Test-Path ".venv")) {
    Write-Host "Creating Python virtual environment in backend\.venv..."
    python -m venv .venv
}

$VenvPython = Join-Path $ScriptDir ".venv\Scripts\python.exe"
$VenvAlembic = Join-Path $ScriptDir ".venv\Scripts\alembic.exe"
$VenvUvicorn = Join-Path $ScriptDir ".venv\Scripts\uvicorn.exe"

Write-Host "Installing dependencies from requirements.txt..."
& $VenvPython -m pip install -r requirements.txt

if (-not (Test-Path ".env")) {
    Copy-Item ".env.example" ".env"
    Write-Host "Created backend\.env from .env.example. Add your free Geoapify & ORS keys to backend\.env (never commit it)."
}

Write-Host "Running Alembic migrations..."
& $VenvAlembic upgrade head

Write-Host ""
Write-Host "Tip for USB Android device testing: run 'adb reverse tcp:8000 tcp:8000' in another terminal."
Write-Host "Starting RouteWise FastAPI server on http://127.0.0.1:8000 ..."
& $VenvUvicorn app.main:app --host 0.0.0.0 --port 8000 --reload

