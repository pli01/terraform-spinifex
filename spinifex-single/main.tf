terraform {
  required_providers {
    openstack = {
      source  = "terraform-provider-openstack/openstack"
      version = "~> 2.1.0"
    }
  }
}

provider "openstack" {}

# --- VARIABLES ---
variable "ssh_public_key" {
  description = "Your SSH public key"
  type        = string
}

variable "bastion_flavor" {
  default = "d2-2" # 1 vCPU, 2 GB RAM (sufficient for bastion + proxy)
}

variable "spinifex_flavor" {
  default = "b3-32" # 8 vCPU, 32 GB RAM recommended for hosting VMs
}

# --- SSH KEY ---
resource "openstack_compute_keypair_v2" "keypair" {
  name       = "spinifex-key"
  public_key = var.ssh_public_key
}

# --- PRIVATE NETWORK & ROUTER ---
data "openstack_networking_network_v2" "ext_net" {
  name = "Ext-Net"
}

resource "openstack_networking_network_v2" "private_net" {
  name           = "spinifex-priv-net"
  admin_state_up = true
}

resource "openstack_networking_subnet_v2" "private_subnet" {
  name            = "spinifex-priv-subnet"
  network_id      = openstack_networking_network_v2.private_net.id
  cidr            = "192.168.100.0/24"
  ip_version      = 4
  dns_nameservers = ["213.186.33.99", "1.1.1.1"]
}

resource "openstack_networking_router_v2" "router" {
  name                = "spinifex-router"
  admin_state_up      = true
  external_network_id = data.openstack_networking_network_v2.ext_net.id
}

resource "openstack_networking_router_interface_v2" "router_interface" {
  router_id = openstack_networking_router_v2.router.id
  subnet_id = openstack_networking_subnet_v2.private_subnet.id
}

# --- SECURITY GROUPS ---
resource "openstack_networking_secgroup_v2" "bastion_sg" {
  name        = "bastion-sg"
  description = "Allows SSH only from the outside"
}

resource "openstack_networking_secgroup_rule_v2" "bastion_ssh" {
  direction         = "ingress"
  ethertype         = "IPv4"
  protocol          = "tcp"
  port_range_min    = 22
  port_range_max    = 22
  remote_ip_prefix  = "0.0.0.0/0" # Restrict to your public IP if possible
  security_group_id = openstack_networking_secgroup_v2.bastion_sg.id
}

resource "openstack_networking_secgroup_v2" "spinifex_sg" {
  name        = "spinifex-sg"
  description = "Allows internal traffic from the private network"
}

resource "openstack_networking_secgroup_rule_v2" "spinifex_internal" {
  direction         = "ingress"
  ethertype         = "IPv4"
  remote_ip_prefix  = "192.168.100.0/24"
  security_group_id = openstack_networking_secgroup_v2.spinifex_sg.id
}

# --- PORTS & BASTION PUBLIC IP ---
resource "openstack_networking_port_v2" "bastion_port" {
  name               = "bastion-port"
  network_id         = openstack_networking_network_v2.private_net.id
  admin_state_up     = true
  security_group_ids = [openstack_networking_secgroup_v2.bastion_sg.id]

  fixed_ip {
    subnet_id  = openstack_networking_subnet_v2.private_subnet.id
    ip_address = "192.168.100.10"
  }
}

resource "openstack_networking_floatingip_v2" "bastion_fip" {
  pool = "Ext-Net"
}

resource "openstack_networking_floatingip_associate_v2" "bastion_fip_assoc" {
  floating_ip = openstack_networking_floatingip_v2.bastion_fip.address
  port_id     = openstack_networking_port_v2.bastion_port.id
}

resource "openstack_networking_port_v2" "spinifex_port" {
  name               = "spinifex-port"
  network_id         = openstack_networking_network_v2.private_net.id
  admin_state_up     = true
  security_group_ids = [openstack_networking_secgroup_v2.spinifex_sg.id]

  fixed_ip {
    subnet_id  = openstack_networking_subnet_v2.private_subnet.id
    ip_address = "192.168.100.21"
  }

  # Required: allows OpenStack to pass through EIPs (100.127.0.x)
  allowed_address_pairs {
    ip_address = "100.127.0.0/24"
  }
}

# --- IMAGES ---
data "openstack_images_image_v2" "debian13" {
  name        = "Debian 13"
  most_recent = true
}

# --- INSTANCE 1: SSH BASTION & HTTP PROXY ---
resource "openstack_compute_instance_v2" "bastion" {
  name        = "bastion-proxy"
  flavor_name = var.bastion_flavor
  key_pair    = openstack_compute_keypair_v2.keypair.name
  image_id    = data.openstack_images_image_v2.debian13.id

  network {
    port = openstack_networking_port_v2.bastion_port.id
  }

  user_data = file("${path.module}/bastion-userdata.sh")
}

# --- INSTANCE 2: SPINIFEX SINGLE NODE ---
resource "openstack_compute_instance_v2" "spinifex" {
  name        = "spinifex-node1"
  flavor_name = var.spinifex_flavor
  key_pair    = openstack_compute_keypair_v2.keypair.name
  image_id    = data.openstack_images_image_v2.debian13.id

  network {
    port = openstack_networking_port_v2.spinifex_port.id
  }

  user_data = file("${path.module}/spinifex-userdata.sh")
}

# --- OUTPUTS ---
output "bastion_public_ip" {
  value = openstack_networking_floatingip_v2.bastion_fip.address
}

output "spinifex_private_ip" {
  value = "192.168.100.21"
}
