#!/bin/bash
set -e

# 0. Disable automatic APT unattended upgrades
systemctl stop unattended-upgrades.service apt-daily.timer apt-daily-upgrade.timer 2>/dev/null || true
systemctl disable unattended-upgrades.service apt-daily.timer apt-daily-upgrade.timer 2>/dev/null || true
systemctl mask unattended-upgrades.service apt-daily.service apt-daily-upgrade.service 2>/dev/null || true
cat << 'EOF' > /etc/apt/apt.conf.d/20auto-upgrades
APT::Periodic::Update-Package-Lists "0";
APT::Periodic::Unattended-Upgrade "0";
APT::Periodic::Download-Upgradeable-Packages "0";
APT::Periodic::AutocleanInterval "0";
EOF

export DEBIAN_FRONTEND=noninteractive
apt-get -qy update && apt-get install -qy tinyproxy frr

# 1. Tinyproxy configuration
sed -i 's/^Allow 127.0.0.1/Allow 127.0.0.1\nAllow 192.168.100.0\/24/' /etc/tinyproxy/tinyproxy.conf

cat << 'CONF' >> /etc/tinyproxy/tinyproxy.conf
ConnectPort 443
ConnectPort 3000
ConnectPort 9999
ConnectPort 8443
CONF

systemctl restart tinyproxy

# 2. Conditional DNS resolution (*.spx3.net) via Spinifex Northstar DNS
mkdir -p /etc/systemd/resolved.conf.d
cat << 'DNS' > /etc/systemd/resolved.conf.d/spinifex.conf
[Resolve]
DNS=192.168.100.21 192.168.100.22 192.168.100.23
Domains=~spx3.net
DNS
ln -sf /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf
systemctl restart systemd-resolved tinyproxy

# 3. BGP configuration (FRRouting) to automatically receive /32 routes for EIPs (100.127.0.x)
sed -i 's/bgpd=no/bgpd=yes/' /etc/frr/daemons
cat << 'FRR' > /etc/frr/frr.conf
ip prefix-list SPINIFEX-EIP seq 5 permit 100.127.0.0/24 ge 32 le 32
!
router bgp 65000
 bgp router-id 192.168.100.10
 no bgp ebgp-requires-policy
 neighbor 192.168.100.21 remote-as 65000
 neighbor 192.168.100.22 remote-as 65000
 neighbor 192.168.100.23 remote-as 65000
 address-family ipv4 unicast
  neighbor 192.168.100.21 prefix-list SPINIFEX-EIP in
  neighbor 192.168.100.22 prefix-list SPINIFEX-EIP in
  neighbor 192.168.100.23 prefix-list SPINIFEX-EIP in
 exit-address-family
FRR

systemctl restart frr
