# openvpn --down hook
param([string]$Dev, [string]$DevType)
Write-Host "[openvpn-down] tunnel $Dev is down"
