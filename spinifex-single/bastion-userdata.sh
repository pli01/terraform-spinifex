#!/bin/bash
set -e

apt-get update && apt-get install -y tinyproxy

# Allow only localhost (via SSH tunnel) and the private network
sed -i 's/^Allow 127.0.0.1/Allow 127.0.0.1\nAllow 192.168.100.0\/24/' /etc/tinyproxy/tinyproxy.conf

# Allow Spinifex API ports (3000, 8000, 443, 80, etc.)
cat << CONF >> /etc/tinyproxy/tinyproxy.conf
ConnectPort 443
ConnectPort 3000
ConnectPort 9999
ConnectPort 8443
CONF

systemctl restart tinyproxy

# Route to the Spinifex VM internal subnet via the Spinifex node
sleep 2
IFACE=$(ip route show default | awk '/default/ {print $5; exit}')
cat << NET > /etc/netplan/60-spinifex-eip-route.yaml
network:
  version: 2
  ethernets:
    $IFACE:
      routes:
        - to: 100.127.0.0/24
          via: 192.168.100.21
NET
chmod 600 /etc/netplan/60-spinifex-eip-route.yaml
netplan apply

# 3. Conditional DNS resolution (*.spx3.net) to Spinifex Northstar DNS
mkdir -p /etc/systemd/resolved.conf.d
cat << DNS > /etc/systemd/resolved.conf.d/spinifex.conf
[Resolve]
DNS=192.168.100.21
Domains=~spx3.net
DNS
systemctl restart systemd-resolved
