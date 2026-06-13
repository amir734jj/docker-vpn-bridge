# openvpn --up hook
param([string]$Dev, [string]$DevType)
Write-Host "[openvpn-up] tunnel $Dev is up"
