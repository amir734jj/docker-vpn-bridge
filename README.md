# docker-vpn-bridge

Turn any Linux box with two network interfaces into a transparent VPN gateway. Plug a device into the output port and it gets VPN'd internet via DHCP -- no client configuration needed.

I built this because I wanted to route my entire home lab through a VPN without touching each device. A mini PC with WiFi + Ethernet (or two Ethernet ports) running Docker is all you need.

```
  Internet
     |
  [eth0/wlan0]  <-- your normal internet connection
     |
  [OpenVPN]     <-- VPN tunnel (tun0)
     |
  [iptables]    <-- NAT from eth1 -> tun0
     |
  [eth1]        <-- output port, runs DHCP
     |
  [switch]      <-- plug in whatever you want
```

## How it works

Your machine connects to a VPN through its internet-facing interface. A DHCP server hands out IPs on the second interface. iptables NATs everything from that interface through the VPN tunnel. Any device plugged into the output port gets an IP and routed-through-VPN internet automatically.

Two Docker containers handle it:
- **vpn-client** -- runs OpenVPN, sets up the interface IP, configures iptables NAT, monitors the tunnel
- **dhcp-server** -- runs dnsmasq, waits for the VPN to come up, serves DHCP leases

Both use `network_mode: host` so they can touch the physical interfaces directly.

## Requirements

- Linux (tested on Ubuntu 22.04/24.04)
- Docker + Docker Compose
- PowerShell (`pwsh`) -- `sudo apt-get install -y powershell` or [install guide](https://learn.microsoft.com/en-us/powershell/scripting/install/install-ubuntu)
- Two network interfaces (WiFi + Ethernet, or two Ethernet ports)
- An `.ovpn` config file from your VPN provider

## Setup

The easiest way:

```powershell
sudo pwsh setup.ps1
```

This walks you through picking interfaces, selecting your `.ovpn` file, and setting DHCP options. It writes a `.env` file.

Or do it manually:

```powershell
Copy-Item .env.example .env
# edit .env -- set your interface names
Copy-Item /path/to/your-vpn.ovpn openvpn/config/
```

If your VPN needs a username/password, create `openvpn/config/credentials.txt`:

```
your_username
your_password
```

and make sure your `.ovpn` has:

```
auth-user-pass /etc/openvpn/credentials.txt
```

## Usage

```powershell
# start
sudo pwsh start-bridge.ps1

# stop
sudo pwsh stop-bridge.ps1

# check what's going on
sudo pwsh diagnostics.ps1
```

Plug devices into your output interface (or a switch connected to it). They get DHCP and VPN automatically.

## Configuration

Edit `.env` to change these:

| Variable | Default | What it does |
|----------|---------|--------------|
| `INPUT_INTERFACE` | `eth0` | Internet-facing interface |
| `LAN_INTERFACE` | `eth1` | Output interface for client devices |
| `DHCP_RANGE_START` | `10.99.0.100` | First IP in DHCP pool |
| `DHCP_RANGE_END` | `10.99.0.200` | Last IP in DHCP pool |
| `DHCP_GATEWAY` | `10.99.0.1` | Gateway IP assigned to the output interface |
| `DHCP_DNS` | `1.1.1.1` | DNS pushed to clients |
| `DHCP_LEASE_TIME` | `12h` | How long DHCP leases last |

## Troubleshooting

```powershell
# VPN container logs
sudo docker logs vpn-client

# OpenVPN log inside the container
sudo docker exec vpn-client cat /var/log/openvpn.log

# DHCP server logs
sudo docker logs dhcp-server

# check iptables rules are in place
sudo docker exec vpn-client iptables -L VPNBRIDGE -n -v
sudo docker exec vpn-client iptables -t nat -L -n -v

# verify you're on the VPN (should show VPN IP)
sudo docker exec vpn-client curl -s ifconfig.me
```

Common issues:
- **VPN won't connect** -- check your `.ovpn` file and credentials. Look at the OpenVPN log.
- **No DHCP** -- make sure the output interface exists and is plugged in. Check `LAN_INTERFACE` in `.env`.
- **Clients get IP but no internet** -- VPN tunnel might not be up yet, or iptables rules didn't apply. Run `diagnostics.ps1`.

## Security

- Credential files are in `.gitignore` -- don't commit them
- iptables rules go in a dedicated `VPNBRIDGE` chain so they don't mess with your host's firewall
- Non-VPN forwarded traffic is dropped (clients can only reach the internet through the tunnel)
- If the tunnel drops, the vpn-client container detects it and restarts OpenVPN automatically

## Project layout

```
docker-compose.yml          # container orchestration
.env.example                # config template
setup.ps1                   # interactive setup wizard
start-bridge.ps1            # starts the bridge (docker compose up)
stop-bridge.ps1             # stops the bridge (docker compose down)
diagnostics.ps1             # checks everything is working
openvpn/
  Dockerfile                # Ubuntu + OpenVPN + pwsh
  entrypoint.ps1            # interface setup, NAT, OpenVPN, monitor loop
  config/
    up.ps1                  # OpenVPN tunnel-up hook
    down.ps1                # OpenVPN tunnel-down hook
    (your .ovpn goes here)
dhcp/
  Dockerfile                # Ubuntu + dnsmasq + pwsh
  entrypoint.ps1            # waits for interface, generates dnsmasq config, runs dnsmasq
  dnsmasq.conf              # default config (overwritten at runtime)
```
