<#
.SYNOPSIS
    Runs all approved RouteWise v2 verification checks locally on Windows PowerShell 5.1.
.DESCRIPTION
    Executes backend Ruff lint/format, Pytest, isolated Alembic round-trip check,
    Flutter dart format/analyze/test (offline-safe), and repository security/v1-isolation checks.
    Makes zero live Google Maps API calls and never modifies v1 backend/ or mobile/.
#>
[CmdletBinding()]
param(
    [switch]$SkipBackend,
    [switch]$SkipMobile
)

$ErrorActionPreference = "Stop"

$RepoRoot = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$V2Root = Join-Path $RepoRoot "routewise_v2"
$BackendDir = Join-Path $V2Root "backend"
$MobileDir = Join-Path $V2Root "mobile"

$Results = @()

function Invoke-Check {
    param(
        [string]$Name,
        [scriptblock]$Action
    )
    Write-Host "`n=== $Name ===" -ForegroundColor Cyan
    $global:LASTEXITCODE = 0
    try {
        & $Action
        if ($LASTEXITCODE -ne 0) {
            throw "Command exited with code $LASTEXITCODE"
        }
        $script:Results += [PSCustomObject]@{ Check = $Name; Status = "PASS" }
    } catch {
        Write-Host "FAILED: $Name - $($_.Exception.Message)" -ForegroundColor Red
        $script:Results += [PSCustomObject]@{ Check = $Name; Status = "FAIL" }
        throw
    }
}

Push-Location $RepoRoot
try {
    if (-not $SkipBackend) {
        $VenvPython = Join-Path $BackendDir ".venv\Scripts\python.exe"
        $VenvAlembic = Join-Path $BackendDir ".venv\Scripts\alembic.exe"
        if (-not (Test-Path $VenvPython)) {
            throw "Backend virtual environment not found at $VenvPython."
        }

        Push-Location $BackendDir
        try {
            Invoke-Check "Backend: Ruff lint" {
                & $VenvPython -m ruff check .
            }
            Invoke-Check "Backend: Ruff format check" {
                & $VenvPython -m ruff format --check .
            }
            Invoke-Check "Backend: Pytest suite" {
                & $VenvPython -m pytest -q
            }
            Invoke-Check "Backend: Alembic reversible migration check" {
                $tmpDb = Join-Path $env:TEMP "routewise_v2_verify_migration.db"
                if (Test-Path $tmpDb) { Remove-Item $tmpDb -Force }
                $prevDbUrl = $env:DATABASE_URL
                $prevEnv = $env:ENVIRONMENT
                try {
                    $env:ENVIRONMENT = "development"
                    $env:DATABASE_URL = "sqlite:///" + ($tmpDb -replace '\\', '/')
                    & $VenvAlembic upgrade head
                    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
                    & $VenvAlembic downgrade base
                    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
                    & $VenvAlembic upgrade head
                } finally {
                    $env:DATABASE_URL = $prevDbUrl
                    $env:ENVIRONMENT = $prevEnv
                    if (Test-Path $tmpDb) { Remove-Item $tmpDb -Force -ErrorAction SilentlyContinue }
                }
            }
        } finally {
            Pop-Location
        }
    }

    if (-not $SkipMobile) {
        $FlutterCmd = Get-Command flutter -ErrorAction SilentlyContinue
        if (-not $FlutterCmd) {
            $CandidateBins = @(
                @(
                    $env:FLUTTER_BIN,
                    "C:\Users\Admin\Downloads\flutter_windows_3.50.2-stable\flutter\bin"
                ) | Where-Object { $_ -and (Test-Path (Join-Path $_ "flutter.bat")) }
            )

            if ($CandidateBins.Count -gt 0) {
                $env:Path = "$($CandidateBins[0]);$env:Path"
            } else {
                throw "Flutter CLI not found on PATH. Set FLUTTER_BIN or add flutter\bin to PATH."
            }
        }

        $prevNoProxy = $env:NO_PROXY
        $env:NO_PROXY = "127.0.0.1,localhost"
        Push-Location $MobileDir
        try {
            Invoke-Check "Mobile: Dart format check" {
                dart format --output=none --set-exit-if-changed lib test
            }
            Invoke-Check "Mobile: Flutter analyze" {
                flutter analyze --no-pub
            }
            Invoke-Check "Mobile: Flutter test suite" {
                flutter test --no-pub
            }
        } finally {
            $env:NO_PROXY = $prevNoProxy
            Pop-Location
        }
    }

    Invoke-Check "Guardrail: No secret files tracked under routewise_v2/" {
        $trackedSecrets = git ls-files `
            "routewise_v2/**/.env" `
            "routewise_v2/**/.env.*" `
            "routewise_v2/**/local.properties" `
            "routewise_v2/**/google-services.json" `
            "routewise_v2/**/*.jks" `
            "routewise_v2/**/*.keystore" `
            ":!:routewise_v2/**/.env.example"
        if ($trackedSecrets) {
            Write-Host "Tracked secret files found:`n$trackedSecrets" -ForegroundColor Red
            exit 1
        }
    }

    Invoke-Check "Guardrail: Root v1 backend/ and mobile/ untouched" {
        $v1Changes = git status --short -- backend mobile
        if ($v1Changes) {
            Write-Host "Unexpected changes in read-only v1 directories:`n$v1Changes" -ForegroundColor Red
            exit 1
        }
    }

    Write-Host "`n=== RouteWise v2 Verification Summary ===" -ForegroundColor Green
    $Results | Format-Table -AutoSize
} finally {
    Pop-Location
}

