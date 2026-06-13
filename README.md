# docker-vpn-bridge

Transparent VPN bridge using Docker: routes traffic from one network interface through OpenVPN and serves it on another interface with DHCP, so anyone plugging into the output port gets VPN-tunneled internet without knowing it.

Works with **WiFi + Ethernet** or **two wired Ethernet ports**.

```
+---------------------------------------------------------+
|                     YOUR MACHINE                        |
|                                                         |
|  +----------+    +--------------+    +--------------+   |
|  |  INPUT   |--->| OpenVPN      |--->| DHCP Server  |   |
|  | (eth0 /  |    | Client (tun0)|    | (dnsmasq)    |   |
|  |  wlan0)  |    |              |    |              |   |
|  +----------+    +------+-------+    +------+-------+   |
|                         | NAT/iptables      |           |
|                         +-----------+-------+           |
|                                |                        |
|                         +------+-------+                |
|                         |   OUTPUT     |                |
|                         |  (eth1)      |                |
|                         +------+-------+                |
+-----------+-------------------++-----------+------------+
                                 |
                    +------------+------------+
                    |   Switch / other devices |
                    |   (get DHCP + VPN auto)  |
                    +-------------------------+
```

## How It Works

1. Your machine's **input interface** (WiFi or Ethernet) has internet access
2. **OpenVPN** establishes a VPN tunnel over that interface
3. A **DHCP server** serves IP addresses on the **output interface**
4. **NAT** routes all output-side client traffic through the VPN tunnel
5. Devices plugged into the output port get internet through the VPN -- transparently

## Platform Support

| Platform | Works? | Method |
|----------|--------|--------|
| **Linux** | Yes | Docker containers (OpenVPN + dnsmasq) with `network_mode: host` |

> Requires Docker, Docker Compose, and PowerShell (`pwsh`) on the Linux host.

## Quick Start

### Option A: Interactive setup wizard (recommended)

```powershell
sudo pwsh setup.ps1
```

The wizard detects your network interfaces, lets you pick input/output, select your `.ovpn` file, and generates `.env` automatically.

### Option B: Manual configuration

#### 1. Configure

```powershell
Copy-Item .env.example .env
# Edit .env with your interface names and DHCP settings
```

#### 2. Add your OpenVPN config

Place your `.ovpn` file in `openvpn/config/`:

```powershell
Copy-Item /path/to/your-vpn.ovpn openvpn/config/
```

If your VPN needs credentials, create `openvpn/config/credentials.txt`:

```
your_username
your_password
```

And add this line to your `.ovpn` file:

```
auth-user-pass /etc/openvpn/credentials.txt
```

#### 3. Start the bridge

```powershell
sudo pwsh start-bridge.ps1
```

#### 4. Connect devices

Plug any device into your output port (or a switch connected to it). They will:
- Get an IP address automatically via DHCP
- Have their internet routed through your VPN
- Have no idea they're on a VPN

#### 5. Stop

```powershell
sudo pwsh stop-bridge.ps1
```

## Configuration

All settings are in `.env`:

| Variable | Default | Description |
|----------|---------|-------------|
| `INPUT_INTERFACE` | `eth0` | Input interface (internet-facing) |
| `LAN_INTERFACE` | `eth1` | Output interface (LAN-facing) |
| `DHCP_RANGE_START` | `10.99.0.100` | First DHCP address |
| `DHCP_RANGE_END` | `10.99.0.200` | Last DHCP address |
| `DHCP_GATEWAY` | `10.99.0.1` | Gateway IP (assigned to LAN interface) |
| `DHCP_DNS` | `1.1.1.1` | DNS server pushed to clients |
| `DHCP_LEASE_TIME` | `12h` | DHCP lease duration |

## Diagnostics

Run the built-in diagnostic script **before** starting (or when troubleshooting):

```powershell
sudo pwsh diagnostics.ps1
```

It checks: Docker, interfaces, OpenVPN config, containers, tunnel, iptables, and DHCP.

Sample output:

```
[1/8] Host Prerequisites
  [PASS] Docker is installed
  [PASS] Running on Linux
  [PASS] /dev/net/tun exists

[2/8] Network Interfaces
  [PASS] LAN interface 'enp3s0' exists (state: UP)

[3/8] Internet Connectivity
  [PASS] Internet reachable (ping 1.1.1.1)

[4/8] OpenVPN Config
  [PASS] OpenVPN config found: ./openvpn/config/myvpn.ovpn
  [PASS] Credentials file exists with username+password

  All checks passed
```

## Troubleshooting

**VPN won't connect:**
```powershell
sudo docker logs vpn-client
sudo docker exec vpn-client cat /var/log/openvpn.log
```

**No DHCP on output interface:**
```powershell
sudo docker logs dhcp-server
```

**Clients get IP but no internet:**
```powershell
sudo docker exec vpn-client iptables -L VPNBRIDGE -n -v
sudo docker exec vpn-client iptables -t nat -L -n -v
```

**Verify VPN is working (should show VPN IP, not your real IP):**
```powershell
sudo docker exec vpn-client curl -s ifconfig.me
```

## Security Notes

- Credentials files are gitignored -- never commit VPN credentials
- iptables rules use a dedicated `VPNBRIDGE` chain -- won't clobber host rules. Drops non-VPN forwarded traffic.
- If the VPN tunnel drops, the monitor loop auto-restarts OpenVPN

## File Structure

```
docker-vpn-bridge/
|-- docker-compose.yml        # Orchestration
|-- .env.example              # Config template
|-- .gitignore
|-- setup.ps1                 # Interactive setup wizard
|-- start-bridge.ps1          # Start VPN bridge
|-- stop-bridge.ps1           # Stop VPN bridge
|-- diagnostics.ps1           # Pre-flight & runtime diagnostics
|-- README.md
|-- openvpn/
|   |-- Dockerfile            # OpenVPN client image (Ubuntu + pwsh)
|   |-- entrypoint.ps1        # Sets up interface, NAT, starts OpenVPN
|   +-- config/
|       |-- README.txt        # Instructions
|       |-- up.ps1            # OpenVPN up hook
|       |-- down.ps1          # OpenVPN down hook
|       +-- (your .ovpn file) # YOUR VPN CONFIG GOES HERE
+-- dhcp/
    |-- Dockerfile            # dnsmasq image (Ubuntu + pwsh)
    |-- entrypoint.ps1        # Waits for interface, generates config, starts dnsmasq
    +-- dnsmasq.conf          # Default dnsmasq config (overwritten at runtime)
```
