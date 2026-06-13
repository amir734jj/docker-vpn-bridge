FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
    openvpn \
    iptables \
    iproute2 \
    curl \
    ca-certificates \
    apt-transport-https \
    wget \
 && wget -q https://packages.microsoft.com/config/ubuntu/24.04/packages-microsoft-prod.deb \
 && dpkg -i packages-microsoft-prod.deb \
 && rm packages-microsoft-prod.deb \
 && apt-get update && apt-get install -y --no-install-recommends powershell \
 && apt-get clean && rm -rf /var/lib/apt/lists/*

COPY entrypoint.ps1 /entrypoint.ps1

ENTRYPOINT ["pwsh", "-NoProfile", "-File", "/entrypoint.ps1"]
