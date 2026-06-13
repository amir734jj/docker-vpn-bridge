<#
.SYNOPSIS
    Interactive setup wizard for docker-vpn-bridge (Linux only).
.DESCRIPTION
    Detects network interfaces, lets you pick input (internet-facing) and output
    (LAN-facing) interfaces, select an OpenVPN config file, and optionally enter
    VPN credentials. Generates .env and copies config files into place.
.EXAMPLE
    sudo pwsh setup.ps1
#>

$ErrorActionPreference = 'Stop'

function Write-Step  { param($N, $Msg) Write-Host "`n[$N] $Msg" -ForegroundColor Cyan }
function Write-Ok    { param($Msg) Write-Host "  [OK] $Msg" -ForegroundColor Green }
function Write-Err   { param($Msg) Write-Host "  [ERR] $Msg" -ForegroundColor Red }

$ProjectRoot = $PSScriptRoot
if (-not $ProjectRoot) { $ProjectRoot = Get-Location }

Write-Host ""
Write-Host "========================================"
Write-Host " docker-vpn-bridge Setup Wizard"
Write-Host "========================================"

# --------------------------------------------------
# Step 1: Detect network interfaces
# --------------------------------------------------
Write-Step "1/5" "Detecting network interfaces..."

$interfaces = @()

# Parse `ip -brief link show` output
$rawLines = ip -brief link show 2>&1 | ForEach-Object { $_.ToString() }
foreach ($line in $rawLines) {
    if ($line -match '^(\S+)\s+(UP|DOWN|UNKNOWN)') {
        $name  = $Matches[1]
        $state = $Matches[2]
        # skip loopback and virtual/docker interfaces
        if ($name -eq 'lo') { continue }
        if ($name -match '^(docker|br-|veth|virbr)') { continue }

        # detect type
        $type = 'ethernet'
        if (Test-Path "/sys/class/net/$name/wireless" -ErrorAction SilentlyContinue) {
            $type = 'wifi'
        } elseif ($name -match '^(tun|tap)') {
            $type = 'tunnel'
            continue  # skip tunnels
        }

        $interfaces += [PSCustomObject]@{
            Index = $interfaces.Count + 1
            Name  = $name
            State = $state
            Type  = $type
        }
    }
}

if ($interfaces.Count -eq 0) {
    Write-Host "  WARNING: No interfaces detected -- enter names manually." -ForegroundColor Yellow
}

if ($interfaces.Count -gt 0) {
    Write-Host ""
    Write-Host "  Available interfaces:" -ForegroundColor White
    Write-Host ""
    Write-Host ("  {0,-6} {1,-20} {2,-8} {3}" -f '#', 'Interface', 'State', 'Type')
    Write-Host ("  {0,-6} {1,-20} {2,-8} {3}" -f '---', '-------------------', '-------', '--------')
    foreach ($iface in $interfaces) {
        $color = if ($iface.State -eq 'UP') { 'Green' } else { 'DarkGray' }
        Write-Host ("  {0,-6} {1,-20} {2,-8} {3}" -f $iface.Index, $iface.Name, $iface.State, $iface.Type) -ForegroundColor $color
    }
}

# --------------------------------------------------
# Step 2: Select INPUT interface (internet-facing)
# --------------------------------------------------
Write-Step "2/5" "Select INPUT interface (internet-facing)"
Write-Host "  This is the interface that has internet access."
Write-Host "  OpenVPN will connect to the VPN server through this interface."
Write-Host ""

if ($interfaces.Count -eq 0) {
    $inputInterface = Read-Host "  Enter the input interface name (e.g., eth0, enp3s0)"
} else {
    while ($true) {
        $pick = Read-Host "  Enter interface number or name"
        $selected = $interfaces | Where-Object { $_.Index -eq [int]$pick -or $_.Name -eq $pick } | Select-Object -First 1
        if ($selected) {
            $inputInterface = $selected.Name
            break
        }
        Write-Host "  Invalid selection, try again." -ForegroundColor Yellow
    }
}

Write-Ok "Input (internet): $inputInterface"

# --------------------------------------------------
# Step 3: Select OUTPUT interface (LAN-facing)
# --------------------------------------------------
Write-Step "3/5" "Select OUTPUT interface (LAN-facing)"
Write-Host "  This is the interface where client devices connect."
Write-Host "  The DHCP server will assign IPs on this interface."
Write-Host ""

if ($interfaces.Count -eq 0) {
    $outputInterface = Read-Host "  Enter the output interface name (e.g., eth1, enp4s0)"
} else {
    $remaining = $interfaces | Where-Object { $_.Name -ne $inputInterface }
    if ($remaining.Count -eq 0) {
        Write-Err "No other interfaces available for output."
        exit 1
    }

    # Re-index for display
    $idx = 1
    foreach ($r in $remaining) { $r.Index = $idx++ }

    Write-Host ("  {0,-6} {1,-20} {2,-8} {3}" -f '#', 'Interface', 'State', 'Type')
    Write-Host ("  {0,-6} {1,-20} {2,-8} {3}" -f '---', '-------------------', '-------', '--------')
    foreach ($iface in $remaining) {
        $color = if ($iface.State -eq 'UP') { 'Green' } else { 'DarkGray' }
        Write-Host ("  {0,-6} {1,-20} {2,-8} {3}" -f $iface.Index, $iface.Name, $iface.State, $iface.Type) -ForegroundColor $color
    }
    Write-Host ""

    while ($true) {
        $pick = Read-Host "  Enter interface number or name"
        $selected = $remaining | Where-Object { $_.Index -eq [int]$pick -or $_.Name -eq $pick } | Select-Object -First 1
        if ($selected) {
            $outputInterface = $selected.Name
            break
        }
        Write-Host "  Invalid selection, try again." -ForegroundColor Yellow
    }
}

if ($outputInterface -eq $inputInterface) {
    Write-Err "Input and output interfaces cannot be the same."
    exit 1
}

Write-Ok "Output (LAN): $outputInterface"

# --------------------------------------------------
# Step 4: Select OpenVPN config file
# --------------------------------------------------
Write-Step "4/5" "Select OpenVPN config file"
Write-Host "  Provide the path to your .ovpn (or .conf) file."
Write-Host "  It will be copied into openvpn/config/."
Write-Host ""

# Check if one already exists in openvpn/config/
$configDir  = Join-Path $ProjectRoot 'openvpn' 'config'
$existing   = Get-ChildItem $configDir -File -ErrorAction SilentlyContinue |
    Where-Object { $_.Extension -in @('.ovpn', '.conf') -and $_.Name -ne 'dnsmasq.conf' }

if ($existing) {
    Write-Host "  Existing config(s) found in openvpn/config/:" -ForegroundColor Yellow
    foreach ($f in $existing) { Write-Host "    - $($f.Name)" }
    Write-Host ""
    $useExisting = Read-Host "  Use existing config? (y/n)"
    if ($useExisting -match '^[Yy]') {
        $ovpnFile = $existing[0]
        Write-Ok "Using existing: $($ovpnFile.Name)"
    }
}

if (-not $ovpnFile) {
    while ($true) {
        $ovpnPath = Read-Host "  Path to .ovpn file"
        $ovpnPath = $ovpnPath.Trim('"', "'", ' ')

        if (-not (Test-Path $ovpnPath)) {
            Write-Host "  File not found: $ovpnPath" -ForegroundColor Yellow
            continue
        }

        $ovpnFile = Get-Item $ovpnPath
        if ($ovpnFile.Extension -notin '.ovpn', '.conf') {
            Write-Host "  File should be .ovpn or .conf" -ForegroundColor Yellow
            continue
        }
        break
    }

    # Copy to openvpn/config/
    $destPath = Join-Path $configDir $ovpnFile.Name
    Copy-Item -Path $ovpnFile.FullName -Destination $destPath -Force
    Write-Ok "Copied $($ovpnFile.Name) -> openvpn/config/"
}

# Check for credentials
$ovpnContent = Get-Content (Join-Path $configDir $ovpnFile.Name) -Raw
if ($ovpnContent -match 'auth-user-pass') {
    Write-Host ""
    Write-Host "  Your VPN config uses authentication." -ForegroundColor Yellow
    $credFile = Join-Path $configDir 'credentials.txt'

    if (Test-Path $credFile) {
        Write-Ok "credentials.txt already exists"
    } else {
        $setupCreds = Read-Host "  Set up credentials now? (y/n)"
        if ($setupCreds -match '^[Yy]') {
            Write-Host ""
            Write-Host "  Enter VPN credentials (stored locally in openvpn/config/credentials.txt):" -ForegroundColor White
            $vpnUser = Read-Host "  Username"
            $vpnPass = Read-Host "  Password" -MaskInput

            Set-Content -Path $credFile -Value "$vpnUser`n$vpnPass"
            Write-Ok "credentials.txt created"

            # Ensure the ovpn config points to the right path
            if ($ovpnContent -notmatch 'auth-user-pass\s+/etc/openvpn/credentials\.txt') {
                Write-Host ""
                Write-Host "  NOTE: Make sure your .ovpn file contains:" -ForegroundColor Yellow
                Write-Host "    auth-user-pass /etc/openvpn/credentials.txt" -ForegroundColor White
            }
        }
    }
}

# --------------------------------------------------
# Step 5: DHCP settings & generate .env
# --------------------------------------------------
Write-Step "5/5" "DHCP settings"

$defaultGateway    = '10.99.0.1'
$defaultRangeStart = '10.99.0.100'
$defaultRangeEnd   = '10.99.0.200'
$defaultDns        = '1.1.1.1'
$defaultLease      = '12h'

Write-Host "  Default DHCP subnet: 10.99.0.0/24"
Write-Host "  Press Enter to accept defaults."
Write-Host ""

$gateway    = Read-Host "  Gateway IP       [$defaultGateway]"
$rangeStart = Read-Host "  DHCP range start [$defaultRangeStart]"
$rangeEnd   = Read-Host "  DHCP range end   [$defaultRangeEnd]"
$dns        = Read-Host "  DNS server       [$defaultDns]"
$lease      = Read-Host "  Lease time       [$defaultLease]"

if ([string]::IsNullOrWhiteSpace($gateway))    { $gateway    = $defaultGateway }
if ([string]::IsNullOrWhiteSpace($rangeStart)) { $rangeStart = $defaultRangeStart }
if ([string]::IsNullOrWhiteSpace($rangeEnd))   { $rangeEnd   = $defaultRangeEnd }
if ([string]::IsNullOrWhiteSpace($dns))        { $dns        = $defaultDns }
if ([string]::IsNullOrWhiteSpace($lease))      { $lease      = $defaultLease }

# --------------------------------------------------
# Generate .env
# --------------------------------------------------
$envContent = @"
# Generated by setup.ps1 on $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')

# INPUT interface (internet-facing -- OpenVPN routes through this)
INPUT_INTERFACE=$inputInterface

# OUTPUT interface (LAN-facing -- clients connect here, gets DHCP)
LAN_INTERFACE=$outputInterface

# DHCP settings for the output LAN
DHCP_RANGE_START=$rangeStart
DHCP_RANGE_END=$rangeEnd
DHCP_SUBNET_MASK=255.255.255.0
DHCP_GATEWAY=$gateway
DHCP_DNS=$dns
DHCP_LEASE_TIME=$lease
"@

$envFile = Join-Path $ProjectRoot '.env'
$overwrite = $true

if (Test-Path $envFile) {
    Write-Host ""
    $confirm = Read-Host "  .env already exists -- overwrite? (y/n)"
    if ($confirm -notmatch '^[Yy]') { $overwrite = $false }
}

if ($overwrite) {
    Set-Content -Path $envFile -Value $envContent
    Write-Ok ".env file generated"
} else {
    Write-Host "  Skipped .env -- keeping existing file." -ForegroundColor Yellow
}

# --------------------------------------------------
# Summary
# --------------------------------------------------
Write-Host ""
Write-Host "========================================"
Write-Host " Setup Complete" -ForegroundColor Green
Write-Host "========================================"
Write-Host ""
Write-Host "  Configuration:" -ForegroundColor White
Write-Host "    Input (internet):  $inputInterface"
Write-Host "    Output (LAN):      $outputInterface"
Write-Host "    OpenVPN config:    $($ovpnFile.Name)"
Write-Host "    Gateway IP:        $gateway"
Write-Host "    DHCP range:        $rangeStart - $rangeEnd"
Write-Host "    DNS:               $dns"
Write-Host ""
Write-Host "  Network flow:" -ForegroundColor White
Write-Host "    $inputInterface (internet) -> OpenVPN (tun0) -> $outputInterface (clients)"
Write-Host ""
Write-Host "  Next steps:" -ForegroundColor White
Write-Host "    1. Review .env if needed"
Write-Host "    2. Run:  sudo pwsh start-bridge.ps1"
Write-Host "    3. Plug client devices into $outputInterface -- they get DHCP + VPN automatically"
Write-Host ""
Write-Host "  Stop:" -ForegroundColor White
Write-Host "    sudo pwsh stop-bridge.ps1"
Write-Host ""
Write-Host "  Diagnostics:" -ForegroundColor White
Write-Host "    sudo pwsh diagnostics.ps1"
Write-Host ""
