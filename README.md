# Spinifex Deployment

This repository provides Terraform and OpenTofu modules to deploy Spinifex, an open-source, AWS-compatible cloud platform, onto an OpenStack environment.

Deployment Modes

- Single node: All-in-one setup for testing or lightweight workloads.
- Multi-node: Distributed cluster setup for larger deployments.


# Usage from your local machine

After tofu apply finishes, wait 3 to 5 minutes for cloud-init to complete the Spinifex setup.

## 1. Configure SSH Access:

Configure the internal controller node and guest VM subnets to route through this jump host.
Configure your `~/.ssh/config` file (replace `<BASTION_IP>` with the `bastion_public_ip` output value):

```
## spinifex
Host ovh-bastion-spinifex
    HostName <BASTION_IP>
    User debian
    # Forwards local port 8888 to Tinyproxy on the bastion
    LocalForward 8888 127.0.0.1:8888
    StrictHostKeyChecking no
    UserKnownHostsFile /dev/null

Host spinifex-node1
    HostName 192.168.100.21
    User debian
    ProxyJump ovh-bastion-spinifex
    StrictHostKeyChecking no
    UserKnownHostsFile /dev/null

# Direct access to future VMs created within Spinifex (100.127.0.x network)
Host 100.127.0.*
    User ubuntu
    IdentityFile ~/.ssh/spinifex-key
    ProxyJump ovh-bastion-spinifex
    StrictHostKeyChecking no
    UserKnownHostsFile /dev/null
```

## 2. Retrieve the AWS credentials generated on the node

```
# Retrieve Spinifex AWS configuration
mkdir -p $HOME/.aws

ssh spinifex-node1 "sudo cat /etc/spinifex/ca.pem" > ~/.aws/spinifex-ca.pem
ssh spinifex-node1 "sudo cat /root/.aws/config" | \
  sed -e 's/localhost/192.168.100.21/g' | \
  sed -e "s|ca_bundle.*|ca_bundle   = /home/$USER/.aws/spinifex-ca.pem|"  > $HOME/.aws/config
ssh spinifex-node1 "sudo cat /root/.aws/credentials"> $HOME/.aws/credentials

```

## 3. Connect via HTTP Proxy:

Use the AWS CLI or the web interface via the HTTP proxy:

Open the tunnel session using `ssh -N ovh-bastion-spinifex`, then, in another terminal:

```
# test
( export HTTP_PROXY="http://127.0.0.1:8888";
  export HTTPS_PROXY="http://127.0.0.1:8888";
  export AWS_PROFILE=spinifex;
  export AWS_PAGER="";
  aws ec2 describe-instance-types
)
```

## 4. Testing your deployment

The `tests/` directory includes helper scripts to validate networking, compute, and managed Kubernetes on your Spinifex cluster.

### Prerequisites

1. Ensure the SSH tunnel (`ssh -N ovh-bastion-spinifex`) is active in another terminal.
2. Export the proxy and Spinifex profile variables in your current shell:

```bash
export HTTP_PROXY="http://127.0.0.1:8888"
export HTTPS_PROXY="http://127.0.0.1:8888"
export AWS_PROFILE=spinifex
export AWS_PAGER=""
```

### Test 1: Create a VPC and an EC2 instance

Run the VPC and instance test script to provision a network, security group, and guest VM:

```bash
./tests/create-vpc-instance.sh
```

Once created, you can connect directly to the guest VM via its private IP (`100.127.0.x`) using your `spinifex-key` SSH configuration:

```bash
ssh -A ubuntu@100.127.0.<INSTANCE_OCTET>
```

### Test 2: Create an EKS cluster

Before running the EKS test, make sure the required base node image (`spinifex-eks-node`) is imported on the controller node. Then launch the cluster creation script:

```bash
./tests/create-eks-cluster.sh
```

Once the cluster and node group become active, configure `kubectl` to inspect your nodes:

```bash
kubectl --kubeconfig ./kubeconfig-my-eks-cluster.yaml get pod -A
kubectl --kubeconfig ./kubeconfig-my-eks-cluster.yaml get nodes -A
```

