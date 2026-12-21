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
apt-get -qy update && apt-get install -qy curl

# 2. Spinifex installation
export HOME=/root
INSTALL_URL=install.mulgadc.com
curl -fsSL https://$INSTALL_URL | bash

/usr/local/share/spinifex/setup-ovn.sh \
     --management \
     --nat-uplink

# Initialize the node in external NAT mode
spx admin init \
  --node node1 \
  --nodes 1 \
  --external-mode=nat \
  --external-pool=100.127.0.10-100.127.0.250 \
  --external-prefix-len=24 \
  --gateway-ip=100.127.0.2 \
  --external-gateway=100.127.0.1

sleep 2
systemctl enable --now spinifex.target

(
  cd /root
  export AWS_PROFILE=spinifex
  export AWS_PAGER=""
  ARCH=$(uname -m | sed 's/aarch64/arm64/')
  INSTANCE_TYPE=t3.micro; [ "$ARCH" = "arm64" ] && INSTANCE_TYPE=t4g.micro
  echo $ARCH $INSTANCE_TYPE
  aws ec2 describe-instance-types

  # Import Ubuntu AMI
  AMI_ID=$(sudo spx admin images import --name ubuntu-26.04-$ARCH | tee /dev/stderr | awk '/Image-ID/ {print $NF}')
  SUFFIX=""; [ "$ARCH" = "arm64" ] && SUFFIX=-arm64

  # Import the system base images
  for img in spinifex-rds-postgres spinifex-rds-mariadb spinifex-ecs-node spinifex-eks-node; do
    spx admin images import --name "$img$SUFFIX"
  done
)
