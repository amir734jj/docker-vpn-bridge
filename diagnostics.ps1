<#
.SYNOPSIS
    docker-vpn-bridge diagnostic script (Linux only).
.DESCRIPTION
    Checks prerequisites and bridge status.
    Usage: sudo pwsh diagnostics.ps1
#>

$ErrorActionPreference = 'Continue'
$Errors = 0

function Write-Pass  { param($Msg) Write-Host "  [PASS] $Msg" -ForegroundColor Green }
function Write-Fail  { param($Msg) $script:Errors++; Write-Host "  [FAIL] $Msg" -ForegroundColor Red }
function Write-Warn  { param($Msg) Write-Host "  [WARN] $Msg" -ForegroundColor Yellow }
function Write-Info  { param($Msg) Write-Host "  [INFO] $Msg" -ForegroundColor Cyan }

Write-Host ""
Write-Host "========================================"
Write-Host " docker-vpn-bridge diagnostics"
Write-Host "========================================"
Write-Host ""

# -------------------------------------------------------
# Load .env
# -------------------------------------------------------
$EnvFile = Join-Path $PSScriptRoot ".env"
$EnvVars = @{}
if (Test-Path $EnvFile) {
    Get-Content $EnvFile | ForEach-Object {
        if ($_ -match '^\s*([^#][^=]+)=(.*)$') {
            $EnvVars[$Matches[1].Trim()] = $Matches[2].Trim()
        }
    }
    Write-Info "Loaded .env file"
} else {
    Write-Warn "No .env file found -- using defaults"
}

$LanInterface  = if ($EnvVars['LAN_INTERFACE'])  { $EnvVars['LAN_INTERFACE'] }  else { 'eth1' }
$DhcpGateway   = if ($EnvVars['DHCP_GATEWAY'])   { $EnvVars['DHCP_GATEWAY'] }   else { '10.99.0.1' }

# -------------------------------------------------------
Write-Host "`n[1/8] Host Prerequisites" -NoNewline; Write-Host ""
# -------------------------------------------------------

# Docker
try {
    $dockerVer = docker --version 2>&1
    if ($LASTEXITCODE -eq 0) { Write-Pass "Docker is installed ($($dockerVer.ToString().Substring(0,50)))" }
    else { Write-Fail "Docker returned error" }
} catch {
    Write-Fail "Docker is not installed"
}

# Docker Compose
try {
    $null = docker compose version 2>&1
    if ($LASTEXITCODE -eq 0) { Write-Pass "Docker Compose is available" }
    else { Write-Fail "Docker Compose not available" }
} catch {
    Write-Fail "Docker Compose not available"
}

# OS check
$kernel = uname -r 2>&1
Write-Pass "Running on Linux (kernel $kernel)"

# Root check
$uid = id -u 2>&1
if ($uid -eq '0') { Write-Pass "Running as root" }
else { Write-Warn "Not running as root -- docker commands may fail" }

# /dev/net/tun
if (Test-Path '/dev/net/tun') { Write-Pass "/dev/net/tun exists" }
else {
    Write-Fail "/dev/net/tun missing -- TUN/TAP kernel module not loaded"
    Write-Host "       Try: sudo modprobe tun"
}

# -------------------------------------------------------
Write-Host "`n[2/8] Network Interfaces"
# -------------------------------------------------------

Write-Host "  Available interfaces:"
$ifaces = ip -brief link show 2>&1
$ifaces | ForEach-Object { Write-Host "    $_" }

# LAN interface
$lanCheck = ip link show $LanInterface 2>&1
if ($LASTEXITCODE -eq 0) {
    $state = ($ifaces | Where-Object { $_ -match "^$LanInterface\s" }) -replace '.*\s(UP|DOWN|UNKNOWN)\s.*', '$1'
    Write-Pass "LAN interface '$LanInterface' exists (state: $state)"
    if ($state -ne 'UP') {
        Write-Warn "$LanInterface is not UP -- plug in Ethernet or run: sudo ip link set $LanInterface up"
    }
} else {
    Write-Fail "LAN interface '$LanInterface' not found"
    Write-Host "       Update LAN_INTERFACE in .env to one of the interfaces listed above"
}

# WiFi
$wirelessDirs = Get-ChildItem '/sys/class/net/*/wireless' -ErrorAction SilentlyContinue
if ($wirelessDirs) {
    foreach ($dir in $wirelessDirs) {
        $wifiName = $dir.FullName.Split('/')[-2]
        Write-Pass "WiFi interface detected: $wifiName"
    }
} else {
    Write-Warn "No WiFi interface detected"
}

# -------------------------------------------------------
Write-Host "`n[3/8] Internet Connectivity"
# -------------------------------------------------------

$null = ping -c 1 -W 3 1.1.1.1 2>&1
if ($LASTEXITCODE -eq 0) { Write-Pass "Internet reachable (ping 1.1.1.1)" }
else { Write-Fail "Cannot reach internet -- input interface must have working internet" }

$null = ping -c 1 -W 3 google.com 2>&1
if ($LASTEXITCODE -eq 0) { Write-Pass "DNS working (ping google.com)" }
else { Write-Warn "DNS resolution may not be working" }

# -------------------------------------------------------
Write-Host "`n[4/8] OpenVPN Config"
# -------------------------------------------------------

$configDir = Join-Path $PSScriptRoot "openvpn" "config"
$ovpnFiles = Get-ChildItem $configDir -Filter '*.ovpn' -ErrorAction SilentlyContinue
$confFiles = Get-ChildItem $configDir -Filter '*.conf' -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -ne 'dnsmasq.conf' }
$allConfigs = @($ovpnFiles) + @($confFiles) | Where-Object { $_ }

if ($allConfigs.Count -gt 0) {
    $ovpnFile = $allConfigs[0]
    Write-Pass "OpenVPN config found: $($ovpnFile.Name)"

    $content = Get-Content $ovpnFile.FullName -Raw

    # Check credentials
    if ($content -match 'auth-user-pass') {
        if ($content -match 'auth-user-pass\s+/etc/openvpn/credentials\.txt') {
            $credFile = Join-Path $configDir "credentials.txt"
            if (Test-Path $credFile) {
                $lines = (Get-Content $credFile).Count
                if ($lines -ge 2) { Write-Pass "Credentials file exists with username+password" }
                else { Write-Fail "credentials.txt needs 2 lines (username line 1, password line 2)" }
            } else {
                Write-Fail "Config references credentials.txt but file is missing"
                Write-Host "       Create openvpn/config/credentials.txt with username on line 1 and password on line 2"
            }
        } else {
            Write-Warn "Config has 'auth-user-pass' -- you may be prompted for credentials"
            Write-Host "       For unattended use, add: auth-user-pass /etc/openvpn/credentials.txt"
        }
    }

    if ($content -match 'redirect-gateway') {
        Write-Pass "Config has redirect-gateway (all traffic through VPN)"
    } else {
        Write-Warn "Config may not have redirect-gateway -- VPN might not route all traffic"
    }
} else {
    Write-Fail "No .ovpn or .conf file in openvpn/config/"
    Write-Host "       Place your VPN provider's config file there"
}

# -------------------------------------------------------
Write-Host "`n[5/8] Services"
# -------------------------------------------------------

foreach ($container in @('vpn-client', 'dhcp-server')) {
    try {
        $state = docker inspect -f '{{.State.Running}}' $container 2>&1
        if ($state -eq 'true') { Write-Pass "$container container is running" }
        else { Write-Info "$container container is not running (state: $state)" }
    } catch {
        Write-Info "$container container not found"
    }
}

# -------------------------------------------------------
Write-Host "`n[6/8] VPN Tunnel"
# -------------------------------------------------------

$tun = ip link show tun0 2>&1
if ($LASTEXITCODE -eq 0) {
    Write-Pass "tun0 interface exists"
    Write-Host "  Tunnel details:"
    ip addr show tun0 2>&1 | ForEach-Object { Write-Host "    $_" }
} else {
    Write-Info "tun0 not found -- VPN is not connected"
}

# -------------------------------------------------------
Write-Host "`n[7/8] IP Forwarding & NAT"
# -------------------------------------------------------

$fwd = Get-Content '/proc/sys/net/ipv4/ip_forward' -ErrorAction SilentlyContinue
if ($fwd -eq '1') { Write-Pass "IP forwarding is enabled" }
else { Write-Info "IP forwarding is disabled (enabled when vpn-client starts)" }

$chain = iptables -L VPNBRIDGE 2>&1
if ($LASTEXITCODE -eq 0) {
    Write-Pass "VPNBRIDGE iptables chain exists"
    Write-Host "  NAT rules:"
    iptables -t nat -L POSTROUTING -n -v 2>&1 | Select-String 'MASQ' | ForEach-Object { Write-Host "    $_" }
    Write-Host "  Forward rules:"
    iptables -L VPNBRIDGE -n -v 2>&1 | ForEach-Object { Write-Host "    $_" }
} else {
    Write-Info "VPNBRIDGE iptables chain not found (created when vpn-client starts)"
}

# -------------------------------------------------------
Write-Host "`n[8/8] LAN Interface Gateway"
# -------------------------------------------------------

$addrOut = ip addr show $LanInterface 2>&1
if ($addrOut -match [regex]::Escape($DhcpGateway)) {
    Write-Pass "$LanInterface has gateway IP $DhcpGateway"
} else {
    Write-Info "$LanInterface does not have IP $DhcpGateway yet (set when vpn-client starts)"
}

# Check for conflicting DHCP servers
$listeners = ss -ulnp 2>&1 | Select-String ':67 ' | Where-Object { $_ -notmatch 'dnsmasq' }
if ($listeners) {
    Write-Warn "Another process is listening on DHCP port 67:"
    $listeners | ForEach-Object { Write-Host "       $_" }
}

# -------------------------------------------------------
Write-Host ""
Write-Host "========================================"
if ($Errors -gt 0) {
    Write-Host " $Errors error(s) found -- fix them before starting" -ForegroundColor Red
} else {
    Write-Host " All checks passed" -ForegroundColor Green
}
Write-Host "========================================"
Write-Host ""

# -------------------------------------------------------
Write-Host "Quick commands:" -NoNewline; Write-Host ""
Write-Host "  Start:            sudo docker compose up -d"
Write-Host "  Stop:             sudo docker compose down"
Write-Host "  VPN logs:         sudo docker logs vpn-client"
Write-Host "  DHCP logs:        sudo docker logs dhcp-server"
Write-Host "  OpenVPN log:      sudo docker exec vpn-client cat /var/log/openvpn.log"
Write-Host "  Check VPN IP:     sudo docker exec vpn-client curl -s ifconfig.me"
Write-Host "  Check host IP:    curl -s ifconfig.me"
Write-Host "  DHCP leases:      sudo docker exec dhcp-server cat /var/lib/misc/dnsmasq.leases"
Write-Host "  Rebuild:          sudo docker compose build --no-cache"
Write-Host ""

exit $Errors
