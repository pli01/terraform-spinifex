# Spinifex Deployment

This repository contains terraform/tofu modules for deploying Spinifex (https://github.com/mulgadc/spinifex),
an Open-source, AWS-compatible cloud.

On an OpenStack cloud using Terraform.

2 modes:
- single node
- multi nodes

# Usage from your local machine

Once `tofu apply` has finished (allow approximately 3 to 5 minutes for the Spinifex cloud-init process to complete the installation):

1. Configure your `~/.ssh/config` file (replace `<BASTION_IP>` with the `bastion_public_ip` output value):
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

# Direct access to future VMs created within Spinifex (10.200.0.x network)
Host 10.200.0.*
    User ubuntu
    ProxyJump ovh-bastion-spinifex
    StrictHostKeyChecking no
    UserKnownHostsFile /dev/null
```

2. Retrieve the AWS credentials generated on the node:

```
# Retrieve Spinifex AWS configuration
mkdir -p $HOME/.aws

ssh spinifex-node1 "sudo cat /etc/spinifex/ca.pem" > ~/.aws/spinifex-ca.pem
ssh spinifex-node1 "sudo cat /root/.aws/config" | 
``` sed -e 's/localhost/192.168.100.21/g' |sed -e "s|ca_bundle.*|ca_bundle   = /home/$USER/.aws/spinifex-ca.pem|"  > $HOME/.aws/config
ssh spinifex-node1 "sudo cat /root/.aws/credentials"> $HOME/.aws/credentials

```

3. Use the AWS CLI or the web interface via the HTTP proxy:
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
