#!/bin/bash
set -e

# Configure HTTP/HTTPS proxy and AWS CLI profile
export HTTP_PROXY="http://127.0.0.1:8888"
export HTTPS_PROXY="http://127.0.0.1:8888"
export AWS_PROFILE=spinifex
export AWS_PAGER=""

# Generate and import SSH key pair if it doesn't already exist
[ -f ~/.ssh/spinifex-key ] || ssh-keygen -t ed25519 -N "" -f ~/.ssh/spinifex-key
[ -f ~/.ssh/spinifex-key.pub ] || ssh-keygen -y -f ~/.ssh/spinifex-key > ~/.ssh/spinifex-key.pub
aws ec2 describe-key-pairs --key-names spinifex-key >/dev/null 2>&1 || \
  aws ec2 import-key-pair --key-name spinifex-key --public-key-material fileb://$HOME/.ssh/spinifex-key.pub

# Retrieve the latest Ubuntu 26.04 AMI ID
AMI_ID=$(aws ec2 describe-images \
  --filters "Name=name,Values=ami-ubuntu-26.04-x86_64" "Name=state,Values=available" \
  --query 'Images | sort_by(@, &CreationDate)[-1].ImageId' \
  --output text)

INSTANCE_TYPE=t3.micro

# Create VPC and attach an Internet Gateway
VPC_ID=$(aws ec2 create-vpc --cidr-block 10.200.0.0/16 \
  --query 'Vpc.VpcId' --output text)

sleep 1
IGW_ID=$(aws ec2 create-internet-gateway \
  --query 'InternetGateway.InternetGatewayId' --output text)

sleep 1
aws ec2 attach-internet-gateway \
  --internet-gateway-id $IGW_ID \
  --vpc-id $VPC_ID

sleep 1
# Create subnet and route table
SUBNET_ID=$(aws ec2 create-subnet \
  --vpc-id $VPC_ID \
  --cidr-block 10.200.1.0/24 \
  --query 'Subnet.SubnetId' --output text)

sleep 1
RT_ID=$(aws ec2 create-route-table \
  --vpc-id $VPC_ID \
  --query 'RouteTable.RouteTableId' --output text)

sleep 1
# Default route to the internet via the IGW
aws ec2 create-route \
  --route-table-id $RT_ID \
  --destination-cidr-block 0.0.0.0/0 \
  --gateway-id $IGW_ID

sleep 1
# Associate the route table with the subnet
aws ec2 associate-route-table \
  --route-table-id $RT_ID \
  --subnet-id $SUBNET_ID

sleep 1
# Enable auto-assign public IP on launch
aws ec2 modify-subnet-attribute \
  --subnet-id $SUBNET_ID \
  --map-public-ip-on-launch

sleep 1
# Retrieve the default security group for the VPC
SG_ID=$(aws ec2 describe-security-groups \
  --filters Name=vpc-id,Values=$VPC_ID \
  --query 'SecurityGroups[0].GroupId' --output text)

sleep 1
# Allow SSH from anywhere
aws ec2 authorize-security-group-ingress \
  --group-id $SG_ID \
  --protocol tcp --port 22 --cidr 0.0.0.0/0

sleep 1
# Allow ICMP (ping) from anywhere
aws ec2 authorize-security-group-ingress \
  --group-id $SG_ID \
  --protocol icmp --port -1 --cidr 0.0.0.0/0

sleep 1
# Verify created network resources
aws ec2 describe-vpcs --vpc-ids $VPC_ID
aws ec2 describe-subnets --subnet-ids $SUBNET_ID
aws ec2 describe-route-tables --route-table-ids $RT_ID
aws ec2 describe-security-groups --group-ids $SG_ID

sleep 1
# Launch the EC2 instance
INSTANCE_ID=$(aws ec2 run-instances \
  --image-id $AMI_ID \
  --instance-type $INSTANCE_TYPE \
  --key-name spinifex-key \
  --subnet-id $SUBNET_ID \
  --security-group-ids $SG_ID \
  --count 1 \
  --query 'Instances[0].InstanceId' --output text)

sleep 1
# Wait for the instance to start and output its public IP
aws ec2 wait instance-running --instance-ids $INSTANCE_ID
PUBLIC_IP=$(aws ec2 describe-instances --instance-ids $INSTANCE_ID \
  --query 'Reservations[0].Instances[0].PublicIpAddress' --output text)

echo "$INSTANCE_ID $PUBLIC_IP"

