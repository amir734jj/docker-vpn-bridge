$ErrorActionPreference = 'Stop'

$LanInterface   = if ($env:LAN_INTERFACE)    { $env:LAN_INTERFACE }    else { 'eth1' }
$DhcpRangeStart = if ($env:DHCP_RANGE_START) { $env:DHCP_RANGE_START } else { '10.99.0.100' }
$DhcpRangeEnd   = if ($env:DHCP_RANGE_END)   { $env:DHCP_RANGE_END }   else { '10.99.0.200' }
$DhcpSubnetMask = if ($env:DHCP_SUBNET_MASK) { $env:DHCP_SUBNET_MASK } else { '255.255.255.0' }
$DhcpGateway    = if ($env:DHCP_GATEWAY)     { $env:DHCP_GATEWAY }     else { '10.99.0.1' }
$DhcpDns        = if ($env:DHCP_DNS)         { $env:DHCP_DNS }         else { '1.1.1.1' }
$DhcpLeaseTime  = if ($env:DHCP_LEASE_TIME)  { $env:DHCP_LEASE_TIME }  else { '12h' }

# -------------------------------------------------------
# Wait for LAN interface AND its IP to be ready
# (vpn-client sets the IP, we just need to wait for it)
# -------------------------------------------------------
Write-Host "[dhcp-server] Waiting for ${LanInterface} with IP ${DhcpGateway}..."
$ready = $false
for ($i = 1; $i -le 60; $i++) {
    $addrOutput = ip addr show $LanInterface 2>&1
    if ($addrOutput -match [regex]::Escape($DhcpGateway)) {
        $ready = $true
        Write-Host "[dhcp-server] ${LanInterface} is ready with ${DhcpGateway}"
        break
    }
    Start-Sleep -Seconds 1
}

if (-not $ready) {
    Write-Host "[dhcp-server] ERROR: ${LanInterface} did not get IP ${DhcpGateway} within 60s"
    Write-Host "[dhcp-server] Current state:"
    ip addr show $LanInterface 2>&1
    exit 1
}

Write-Host "[dhcp-server] Generating dnsmasq config..."

$dnsmasqConf = @"
# Only listen on the LAN interface
interface=${LanInterface}
bind-interfaces

# DHCP range
dhcp-range=${DhcpRangeStart},${DhcpRangeEnd},${DhcpSubnetMask},${DhcpLeaseTime}

# Set default gateway to the vpn-client container's LAN IP
dhcp-option=3,${DhcpGateway}

# DNS servers
dhcp-option=6,${DhcpDns}

# Authoritative DHCP server
dhcp-authoritative

# Logging
log-dhcp
log-queries

# Don't use /etc/resolv.conf -- use upstream DNS directly
no-resolv
server=${DhcpDns}

# Don't read /etc/hosts
no-hosts
"@

Set-Content -Path '/etc/dnsmasq.conf' -Value $dnsmasqConf

Write-Host "[dhcp-server] Starting dnsmasq on ${LanInterface}"
Write-Host "  DHCP range: ${DhcpRangeStart} - ${DhcpRangeEnd}"
Write-Host "  Gateway:    ${DhcpGateway}"
Write-Host "  DNS:        ${DhcpDns}"
Write-Host ""

# exec equivalent: replace process with dnsmasq
& dnsmasq --no-daemon --log-facility=-
