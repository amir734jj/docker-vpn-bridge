<#
.SYNOPSIS
    Stop the VPN bridge via Docker Compose (Linux only).
.EXAMPLE
    sudo pwsh stop-bridge.ps1
#>

$ErrorActionPreference = 'Stop'

$ProjectRoot = $PSScriptRoot
if (-not $ProjectRoot) { $ProjectRoot = Get-Location }

Write-Host ""
Write-Host "========================================"
Write-Host " docker-vpn-bridge -- Stopping"
Write-Host "========================================"
Write-Host ""

Write-Host "Stopping via Docker Compose..." -ForegroundColor Cyan
Push-Location $ProjectRoot
try {
    docker compose down
    if ($LASTEXITCODE -eq 0) {
        Write-Host "VPN Bridge stopped." -ForegroundColor Green
    } else {
        Write-Host "docker compose down failed." -ForegroundColor Red
    }
} finally {
    Pop-Location
}
