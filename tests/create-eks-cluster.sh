#!/usr/bin/env bash
set -euo pipefail

# --- PARAMETERS ---
CLUSTER_NAME="${1:-my-eks-cluster}"
NODEGROUP_NAME="${CLUSTER_NAME}-ng"
INSTANCE_TYPE="${INSTANCE_TYPE:-t3.medium}"
DESIRED_NODES="${DESIRED_NODES:-1}"
MIN_NODES="${MIN_NODES:-1}"
MAX_NODES="${MAX_NODES:-2}"
K8S_VERSION="${K8S_VERSION:-1.32}"

# --- SPINIFEX & LOCAL PROXY CONFIGURATION ---
export HTTP_PROXY="http://127.0.0.1:8888"
export HTTPS_PROXY="http://127.0.0.1:8888"
export AWS_PROFILE="spinifex"
KUBECONFIG_OUT="./kubeconfig-${CLUSTER_NAME}.yaml"

spx_aws() {
  aws "$@"
}

echo "=== 1. Creating IAM roles (Cluster & Nodes) ==="
CLUSTER_ROLE="spinifex-eks-cluster-role"
NODE_ROLE="spinifex-eks-node-role"

if ! spx_aws iam get-role --role-name "$CLUSTER_ROLE" >/dev/null 2>&1; then
  spx_aws iam create-role \
    --role-name "$CLUSTER_ROLE" \
    --assume-role-policy-document '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"eks.amazonaws.com"},"Action":"sts:AssumeRole"}]}' >/dev/null
  spx_aws iam attach-role-policy \
    --role-name "$CLUSTER_ROLE" \
    --policy-arn "arn:aws:iam::aws:policy/AmazonEKSClusterPolicy"
fi
CLUSTER_ROLE_ARN=$(spx_aws iam get-role --role-name "$CLUSTER_ROLE" --query "Role.Arn" --output text)

if ! spx_aws iam get-role --role-name "$NODE_ROLE" >/dev/null 2>&1; then
  spx_aws iam create-role \
    --role-name "$NODE_ROLE" \
    --assume-role-policy-document '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"eks.amazonaws.com"},"Action":"sts:AssumeRole"}]}' >/dev/null
  for policy in AmazonEKSWorkerNodePolicy AmazonEKS_CNI_Policy AmazonEC2ContainerRegistryReadOnly; do
    spx_aws iam attach-role-policy \
      --role-name "$NODE_ROLE" \
      --policy-arn "arn:aws:iam::aws:policy/${policy}"
  done
fi
NODE_ROLE_ARN=$(spx_aws iam get-role --role-name "$NODE_ROLE" --query "Role.Arn" --output text)

echo "=== 2. Retrieving VPC and Subnets ==="
VPC_ID=$(spx_aws ec2 describe-vpcs --filters "Name=isDefault,Values=true" --query "Vpcs[0].VpcId" --output text)
if [ "$VPC_ID" = "None" ] || [ -z "$VPC_ID" ]; then
  VPC_ID=$(spx_aws ec2 describe-vpcs --query "Vpcs[0].VpcId" --output text)
fi

SUBNET_IDS=$(spx_aws ec2 describe-subnets --filters "Name=vpc-id,Values=$VPC_ID" --query "Subnets[*].SubnetId" --output text | tr '\t' ',')
if [ -z "$SUBNET_IDS" ]; then
  echo "Error: No subnets found in VPC $VPC_ID."
  exit 1
fi
echo "VPC: $VPC_ID | Subnets: $SUBNET_IDS"

echo "=== 3. Creating EKS cluster '$CLUSTER_NAME' ==="
if ! spx_aws eks describe-cluster --name "$CLUSTER_NAME" >/dev/null 2>&1; then
  spx_aws eks create-cluster \
    --name "$CLUSTER_NAME" \
    --kubernetes-version "$K8S_VERSION" \
    --role-arn "$CLUSTER_ROLE_ARN" \
    --access-config authenticationMode=API,bootstrapClusterCreatorAdminPermissions=true \
    --resources-vpc-config "subnetIds=${SUBNET_IDS},endpointPublicAccess=true,endpointPrivateAccess=true,publicAccessCidrs=0.0.0.0/0" >/dev/null
fi

echo "Waiting for cluster '$CLUSTER_NAME' to become ACTIVE..."
spx_aws eks wait cluster-active --name "$CLUSTER_NAME"
echo "Cluster '$CLUSTER_NAME' is ACTIVE."

echo "=== 4. Creating Node Group '$NODEGROUP_NAME' ($DESIRED_NODES x $INSTANCE_TYPE) ==="
IFS=',' read -ra SUBNET_ARRAY <<< "$SUBNET_IDS"
if ! spx_aws eks describe-nodegroup --cluster-name "$CLUSTER_NAME" --nodegroup-name "$NODEGROUP_NAME" >/dev/null 2>&1; then
  spx_aws eks create-nodegroup \
    --cluster-name "$CLUSTER_NAME" \
    --nodegroup-name "$NODEGROUP_NAME" \
    --node-role "$NODE_ROLE_ARN" \
    --subnets "${SUBNET_ARRAY[@]}" \
    --instance-types "$INSTANCE_TYPE" \
    --scaling-config "minSize=${MIN_NODES},maxSize=${MAX_NODES},desiredSize=${DESIRED_NODES}" >/dev/null
fi

echo "Waiting for Node Group '$NODEGROUP_NAME' to become ACTIVE..."
spx_aws eks wait nodegroup-active --cluster-name "$CLUSTER_NAME" --nodegroup-name "$NODEGROUP_NAME"
echo "Node Group '$NODEGROUP_NAME' is ACTIVE."

echo "=== 5. Generating kubeconfig via AWS CLI ($KUBECONFIG_OUT) ==="
spx_aws eks update-kubeconfig \
  --name "$CLUSTER_NAME" \
  --kubeconfig "$KUBECONFIG_OUT"

echo ""
echo "Cluster ready! Run:"
echo "  export HTTP_PROXY=\"$HTTP_PROXY\" HTTPS_PROXY=\"$HTTPS_PROXY\" AWS_PROFILE=\"$AWS_PROFILE\""
echo "  kubectl --kubeconfig $KUBECONFIG_OUT get nodes"

