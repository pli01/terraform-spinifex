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
  default = "d2-2"
}

variable "spinifex_flavor" {
  default = "b3-32"
}

variable "node_count" {
  default = 3
}

locals {
  mgmt_ips         = [for i in range(var.node_count) : "192.168.100.${21 + i}"]
  node1_ip         = local.mgmt_ips[0]
  nats_routes      = join(",", [for ip in local.mgmt_ips : "${ip}:4248"])
  predastore_nodes = join(",", local.mgmt_ips)
}

# --- SSH KEY ---
resource "openstack_compute_keypair_v2" "keypair" {
  name       = "spinifex-key"
  public_key = var.ssh_public_key
}

data "openstack_networking_network_v2" "ext_net" {
  name = "Ext-Net"
}

# ==============================================================================
# SINGLE NETWORK: MANAGEMENT, API, NATS, OVN OVERLAY & ROUTED EIPS (192.168.100.0/24)
# ==============================================================================
resource "openstack_networking_network_v2" "private_net" {
  name           = "spinifex-priv-net"
  admin_state_up = "true"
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

resource "openstack_networking_router_interface_v2" "router_if" {
  router_id = openstack_networking_router_v2.router.id
  subnet_id = openstack_networking_subnet_v2.private_subnet.id
}

# ==============================================================================
# SECURITY GROUPS
# ==============================================================================
resource "openstack_networking_secgroup_v2" "bastion_sg" {
  name        = "bastion-sg"
  description = "External SSH + internal cluster and EIP return traffic"
}

resource "openstack_networking_secgroup_rule_v2" "bastion_ssh" {
  direction         = "ingress"
  ethertype         = "IPv4"
  protocol          = "tcp"
  port_range_min    = 22
  port_range_max    = 22
  remote_ip_prefix  = "0.0.0.0/0"
  security_group_id = openstack_networking_secgroup_v2.bastion_sg.id
}

resource "openstack_networking_secgroup_rule_v2" "bastion_internal" {
  direction         = "ingress"
  ethertype         = "IPv4"
  remote_ip_prefix  = "192.168.100.0/24"
  security_group_id = openstack_networking_secgroup_v2.bastion_sg.id
}

resource "openstack_networking_secgroup_rule_v2" "bastion_eip_in" {
  direction         = "ingress"
  ethertype         = "IPv4"
  remote_ip_prefix  = "100.127.0.0/24"
  security_group_id = openstack_networking_secgroup_v2.bastion_sg.id
}

resource "openstack_networking_secgroup_v2" "spinifex_sg" {
  name        = "spinifex-sg"
  description = "Allows internal cluster traffic and 100.127.0.0/24 EIPs"
}

resource "openstack_networking_secgroup_rule_v2" "spinifex_internal" {
  direction         = "ingress"
  ethertype         = "IPv4"
  remote_ip_prefix  = "192.168.100.0/24"
  security_group_id = openstack_networking_secgroup_v2.spinifex_sg.id
}

resource "openstack_networking_secgroup_rule_v2" "spinifex_eip_in" {
  direction         = "ingress"
  ethertype         = "IPv4"
  remote_ip_prefix  = "100.127.0.0/24"
  security_group_id = openstack_networking_secgroup_v2.spinifex_sg.id
}

# ==============================================================================
# NETWORK PORTS
# ==============================================================================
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

resource "openstack_networking_port_v2" "spinifex_ports" {
  count              = var.node_count
  name               = "spinifex-port-${count.index + 1}"
  network_id         = openstack_networking_network_v2.private_net.id
  admin_state_up     = true
  security_group_ids = [openstack_networking_secgroup_v2.spinifex_sg.id]

  fixed_ip {
    subnet_id  = openstack_networking_subnet_v2.private_subnet.id
    ip_address = local.mgmt_ips[count.index]
  }

  # Required: allows OpenStack anti-spoofing to pass 100.127.0.x EIP packets
  allowed_address_pairs {
    ip_address = "100.127.0.0/24"
  }
}

# --- DEBIAN 13 IMAGE ---
data "openstack_images_image_v2" "debian13" {
  name        = "Debian 13"
  most_recent = true
}

# ==============================================================================
# INSTANCES (BASTION + 3 SPINIFEX NODES)
# ==============================================================================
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

resource "openstack_compute_instance_v2" "spinifex_nodes" {
  count       = var.node_count
  name        = "spinifex-node${count.index + 1}"
  flavor_name = var.spinifex_flavor
  key_pair    = openstack_compute_keypair_v2.keypair.name
  image_id    = data.openstack_images_image_v2.debian13.id

  network {
    port = openstack_networking_port_v2.spinifex_ports[count.index].id
  }

  user_data = templatefile("${path.module}/spinifex-userdata.sh.tftpl", {
    node_index       = count.index + 1
    node_name        = "node${count.index + 1}"
    node_count       = var.node_count
    local_ip         = local.mgmt_ips[count.index]
    node1_ip         = local.node1_ip
    nats_routes      = local.nats_routes
    predastore_nodes = local.predastore_nodes
  })
}

# --- OUTPUTS ---
output "bastion_public_ip" {
  value = openstack_networking_floatingip_v2.bastion_fip.address
}

output "spinifex_mgmt_ips" {
  value = local.mgmt_ips
}

output "spinifex_eip_pool" {
  value = "100.127.0.10 - 100.127.0.250 (BGP dynamic routing to bastion)"
}

