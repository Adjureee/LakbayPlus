<#
.SYNOPSIS
    Unified automated test & smoke-check runner for Lakbay+ monorepo.
.DESCRIPTION
    Runs focused backend (pytest), traveler_app (flutter analyze + test),
    admin_app (flutter analyze + test), and optional live API smoke checks
    without spending live Groq/Gemini AI quota.
#>
param(
    [switch]$SkipLive,
    [switch]$SkipAnalyze
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot

function Invoke-Step {
    param([string]$Label, [scriptblock]$Block)
    Write-Host "`n=== $Label ===" -ForegroundColor Cyan
    & $Block
    if ($LASTEXITCODE -ne 0) {
        throw "Step failed ($LASTEXITCODE): $Label"
    }
}

Push-Location $RepoRoot
try {
    Invoke-Step "1/4 Backend (services/api) pytest" {
        Push-Location "$RepoRoot\services\api"
        try {
            .\.venv\Scripts\python.exe -m pytest -q `
                scripts/test_enrich_davao_catalog.py `
                scripts/test_import_layla_davao_catalog.py `
                tests/test_phase3_categories.py `
                tests/test_phase3_recommendations.py `
                tests/test_nature_scoring.py `
                tests/test_top_places_nature.py `
                tests/test_top_places_scoring.py `
                tests/test_route_feasible_recommendations.py `
                tests/test_planning_chat.py `
                tests/test_planning_ai_save.py
        } finally { Pop-Location }
    }

    Invoke-Step "2/4 Traveler App (apps/traveler_app)" {
        Push-Location "$RepoRoot\apps\traveler_app"
        try {
            if (-not $SkipAnalyze) {
                flutter analyze --no-pub
                if ($LASTEXITCODE -ne 0) { return }
            }
            flutter test --no-pub -j 2 `
                test/phase3_categories_browse_test.dart `
                test/phase2_catalog_planner_fallback_test.dart `
                test/trip_hero_stays_test.dart `
                test/high_grade_planner_test.dart
        } finally { Pop-Location }
    }

    Invoke-Step "3/4 Admin App (apps/admin_app)" {
        Push-Location "$RepoRoot\apps\admin_app"
        try {
            if (-not $SkipAnalyze) {
                flutter analyze --no-pub
                if ($LASTEXITCODE -ne 0) { return }
            }
            flutter test --no-pub -j 2 `
                test/api_service_test.dart `
                test/admin_directories_test.dart
        } finally { Pop-Location }
    }

    if (-not $SkipLive) {
        Invoke-Step "4/4 Live Render API Smoke Check" {
            Push-Location "$RepoRoot\services\api"
            try {
                .\.venv\Scripts\python.exe -B -c "import httpx; h=httpx.get('https://lakbay-api-rioi.onrender.com/api/v1/health', timeout=20); assert h.status_code==200; f=httpx.get('https://lakbay-api-rioi.onrender.com/api/v1/destinations/facets', timeout=20).json(); keys=[g['key'] for g in f['groups']]; assert 'other' not in keys, keys; print('Live OK: total_places=', f['total_places'], 'groups=', [(g['key'], g['count']) for g in f['groups']])"
                if ($LASTEXITCODE -ne 0) { return }
                .\.venv\Scripts\python.exe -m scripts.import_layla_davao_catalog --dry-run
            } finally { Pop-Location }
        }
    }

    Write-Host "`nALL AUTOMATED CHECKS PASSED." -ForegroundColor Green
} finally {
    Pop-Location
}
