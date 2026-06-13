# Called by OpenVPN when tunnel comes up
param([string]$Dev, [string]$DevType)
Write-Host "[openvpn-up] VPN tunnel interface $Dev is UP"
