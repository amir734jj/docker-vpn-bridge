<#
.SYNOPSIS
    Start the VPN bridge via Docker Compose (Linux only).
.EXAMPLE
    sudo pwsh start-bridge.ps1
#>

$ErrorActionPreference = 'Stop'

$ProjectRoot = $PSScriptRoot
if (-not $ProjectRoot) { $ProjectRoot = Get-Location }

# Load .env
$EnvFile = Join-Path $ProjectRoot '.env'
$Config = @{}
if (Test-Path $EnvFile) {
    Get-Content $EnvFile | ForEach-Object {
        if ($_ -match '^\s*([^#][^=]+)=(.*)$') {
            $Config[$Matches[1].Trim()] = $Matches[2].Trim()
        }
    }
} else {
    Write-Host "No .env file found. Run setup.ps1 first." -ForegroundColor Red
    exit 1
}

$InputInterface  = if ($Config['INPUT_INTERFACE']) { $Config['INPUT_INTERFACE'] } else { 'eth0' }
$OutputInterface = if ($Config['LAN_INTERFACE'])   { $Config['LAN_INTERFACE'] }   else { 'eth1' }
$DhcpGateway     = if ($Config['DHCP_GATEWAY'])    { $Config['DHCP_GATEWAY'] }    else { '10.99.0.1' }

Write-Host ""
Write-Host "========================================"
Write-Host " docker-vpn-bridge -- Starting"
Write-Host "========================================"
Write-Host ""
Write-Host "  Input:   $InputInterface"
Write-Host "  Output:  $OutputInterface"
Write-Host "  Gateway: $DhcpGateway"
Write-Host ""

Write-Host "Starting via Docker Compose..." -ForegroundColor Cyan
Push-Location $ProjectRoot
try {
    docker compose up -d --build
    if ($LASTEXITCODE -ne 0) {
        Write-Host "ERROR: docker compose failed." -ForegroundColor Red
        exit 1
    }
    Write-Host ""
    Write-Host "VPN Bridge is starting. Check status:" -ForegroundColor Green
    Write-Host "  docker logs vpn-client"
    Write-Host "  docker logs dhcp-server"
    Write-Host "  pwsh diagnostics.ps1"
} finally {
    Pop-Location
}
