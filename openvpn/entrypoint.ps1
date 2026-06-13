# vpn-client entrypoint
# Sets up the LAN interface, enables NAT, starts OpenVPN, and watches the tunnel.

$ErrorActionPreference = 'Stop'

$LanInterface = if ($env:LAN_INTERFACE) { $env:LAN_INTERFACE } else { 'eth1' }
$DhcpGateway  = if ($env:DHCP_GATEWAY)  { $env:DHCP_GATEWAY }  else { '10.99.0.1' }
$VpnLogLevel  = if ($env:VPN_LOG_LEVEL) { $env:VPN_LOG_LEVEL } else { '3' }
$ChainName    = 'VPNBRIDGE'

# make sure the LAN interface exists before we do anything
Write-Host "[vpn-client] Checking LAN interface ${LanInterface}..."
$linkCheck = ip link show $LanInterface 2>&1
if ($LASTEXITCODE -ne 0) {
    Write-Host "[vpn-client] ERROR: Interface '${LanInterface}' does not exist."
    Write-Host "[vpn-client] Available interfaces:"
    ip -brief link show
    Write-Host ""
    Write-Host "[vpn-client] Set LAN_INTERFACE in your .env file to the correct Ethernet interface."
    exit 1
}

# put our gateway IP on the LAN port
Write-Host "[vpn-client] Configuring ${LanInterface} with IP ${DhcpGateway}/24..."
ip addr flush dev $LanInterface 2>$null
ip addr add "${DhcpGateway}/24" dev $LanInterface
ip link set $LanInterface up

Write-Host "[vpn-client] Enabling IP forwarding..."
Set-Content -Path '/proc/sys/net/ipv4/ip_forward' -Value '1'

# grab the first .ovpn or .conf we find
$ovpnConfig = Get-ChildItem /etc/openvpn -File |
    Where-Object { $_.Extension -in @('.ovpn', '.conf') -and $_.Name -ne 'dnsmasq.conf' } |
    Select-Object -First 1

if (-not $ovpnConfig) {
    Write-Host "[vpn-client] ERROR: No .ovpn or .conf file found in /etc/openvpn/"
    Write-Host "[vpn-client] Place your OpenVPN config file in ./openvpn/config/"
    Write-Host "[vpn-client] Files found in /etc/openvpn/:"
    Get-ChildItem /etc/openvpn | ForEach-Object { Write-Host "  $($_.Name)" }
    exit 1
}

Write-Host "[vpn-client] Using OpenVPN config: $($ovpnConfig.FullName)"

Write-Host "[vpn-client] Starting OpenVPN..."
openvpn --config $ovpnConfig.FullName `
    --verb $VpnLogLevel `
    --script-security 2 `
    --up 'pwsh -NoProfile -File /etc/openvpn/up.ps1' `
    --down 'pwsh -NoProfile -File /etc/openvpn/down.ps1' `
    --log /var/log/openvpn.log `
    --writepid /var/run/openvpn.pid `
    --daemon

# wait for tun0 to show up (give it 60s)
Write-Host "[vpn-client] Waiting for VPN tunnel (tun0)..."
$tunnelUp = $false
for ($i = 1; $i -le 60; $i++) {
    ip link show tun0 2>$null | Out-Null
    if ($LASTEXITCODE -eq 0) {
        $tunnelUp = $true
        Write-Host "[vpn-client] VPN tunnel is UP after ${i}s"
        break
    }
    if ($i % 10 -eq 0) {
        Write-Host "[vpn-client]   ...still waiting (${i}s). Last log line:"
        Get-Content /var/log/openvpn.log -Tail 1 -ErrorAction SilentlyContinue
    }
    Start-Sleep -Seconds 1
}

if (-not $tunnelUp) {
    Write-Host "[vpn-client] ERROR: VPN tunnel did not come up within 60 seconds"
    Write-Host "[vpn-client] === OpenVPN log (last 30 lines) ==="
    Get-Content /var/log/openvpn.log -Tail 30 -ErrorAction SilentlyContinue
    exit 1
}

Write-Host "[vpn-client] Tunnel details:"
ip addr show tun0

# iptables NAT -- dedicated chain so we don't clobber host rules
Write-Host "[vpn-client] Setting up NAT: ${LanInterface} -> tun0"

# flush anything from a previous run
iptables -t nat -D POSTROUTING -o tun0 -j MASQUERADE 2>$null
iptables -D FORWARD -j $ChainName 2>$null
iptables -F $ChainName 2>$null
iptables -X $ChainName 2>$null

iptables -N $ChainName
iptables -A $ChainName -i $LanInterface -o tun0 -j ACCEPT
iptables -A $ChainName -i tun0 -o $LanInterface -m state --state RELATED,ESTABLISHED -j ACCEPT
iptables -A $ChainName -i $LanInterface -j DROP  # drop anything not going through the tunnel
iptables -I FORWARD 1 -j $ChainName
iptables -t nat -A POSTROUTING -o tun0 -j MASQUERADE

Write-Host ""
Write-Host "  ============================================"
Write-Host "  VPN Bridge is ACTIVE"
Write-Host "  ============================================"
Write-Host "  Input -> OpenVPN (tun0) -> ${LanInterface}"
Write-Host ""
Write-Host "  Clients on ${LanInterface} will get DHCP and"
Write-Host "  all their traffic routes through the VPN."
Write-Host "  ============================================"
Write-Host ""

# keep checking tun0 -- if it disappears, restart openvpn
while ($true) {
    ip link show tun0 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Write-Host "[vpn-client] WARNING: VPN tunnel went down! Restarting..."
        iptables -t nat -D POSTROUTING -o tun0 -j MASQUERADE 2>$null

        openvpn --config $ovpnConfig.FullName `
            --verb $VpnLogLevel `
            --script-security 2 `
            --up 'pwsh -NoProfile -File /etc/openvpn/up.ps1' `
            --down 'pwsh -NoProfile -File /etc/openvpn/down.ps1' `
            --log /var/log/openvpn.log `
            --writepid /var/run/openvpn.pid `
            --daemon

        for ($j = 1; $j -le 30; $j++) {
            ip link show tun0 2>$null | Out-Null
            if ($LASTEXITCODE -eq 0) {
                Write-Host "[vpn-client] VPN tunnel restored."
                iptables -t nat -A POSTROUTING -o tun0 -j MASQUERADE
                break
            }
            Start-Sleep -Seconds 1
        }
    }
    Start-Sleep -Seconds 5
}
