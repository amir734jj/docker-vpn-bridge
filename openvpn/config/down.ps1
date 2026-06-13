# Called by OpenVPN when tunnel goes down
param([string]$Dev, [string]$DevType)
Write-Host "[openvpn-down] VPN tunnel interface $Dev is DOWN"
