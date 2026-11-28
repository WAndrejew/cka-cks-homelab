locals {
  network_prefix = tonumber(split("/", var.network_cidr)[1])
  gateway_ip     = cidrhost(var.network_cidr, 1)
  dhcp_start_ip  = cidrhost(var.network_cidr, 100)
  dhcp_end_ip    = cidrhost(var.network_cidr, 199)

  # Versioned name: a new image serial yields a new backing path, which forces a planned
  # replacement of all overlays instead of silently swapping their backing file.
  ubuntu_base_volume_name = "ubuntu-26.04-amd64-${var.ubuntu_cloud_image_serial}.qcow2"

  control_plane_node = {
    name       = "${var.vm_name_prefix}-cp-01"
    fqdn       = "${var.vm_name_prefix}-cp-01.${var.dns_domain}"
    role       = "control-plane"
    ip         = cidrhost(var.network_cidr, 11)
    mac        = "52:54:00:20:00:11"
    vcpu       = var.control_plane_vcpu
    memory_mib = var.control_plane_memory_mib
    disk_gib   = var.control_plane_disk_gib
  }

  worker_nodes = {
    for idx in range(var.worker_count) :
    format("%s-wk-%02d", var.vm_name_prefix, idx + 1) => {
      name       = format("%s-wk-%02d", var.vm_name_prefix, idx + 1)
      fqdn       = format("%s-wk-%02d.%s", var.vm_name_prefix, idx + 1, var.dns_domain)
      role       = "worker"
      ip         = cidrhost(var.network_cidr, 21 + idx)
      mac        = format("52:54:00:20:00:%02x", 33 + idx)
      vcpu       = var.worker_vcpu
      memory_mib = var.worker_memory_mib
      disk_gib   = var.worker_disk_gib
    }
  }

  all_nodes = merge(
    { (local.control_plane_node.name) = local.control_plane_node },
    local.worker_nodes
  )

  total_vm_memory_mib = var.control_plane_memory_mib + (var.worker_count * var.worker_memory_mib)
  total_vm_vcpu       = var.control_plane_vcpu + (var.worker_count * var.worker_vcpu)
  total_vm_disk_gib   = var.control_plane_disk_gib + (var.worker_count * var.worker_disk_gib)
}

# Storage pool for base cloud images, thin-provisioned VM overlays, and Cloud-Init ISOs
resource "libvirt_pool" "homelab" {
  name = var.pool_name
  type = "dir"

  target = {
    path = var.pool_path
  }

  lifecycle {
    precondition {
      condition = local.total_vm_memory_mib <= var.max_total_vm_memory_mib
      error_message = format(
        "Planned VM memory (%d MiB = %d MiB CP + %d * %d MiB workers) exceeds max_total_vm_memory_mib (%d MiB) on the 7.5 GiB physical host. To run worker_count = 2 safely, explicitly reduce control_plane_memory_mib (e.g., 2048) and worker_memory_mib (e.g., 1792).",
        local.total_vm_memory_mib,
        var.control_plane_memory_mib,
        var.worker_count,
        var.worker_memory_mib,
        var.max_total_vm_memory_mib
      )
    }
  }
}

# Shared read-only Ubuntu 26.04 LTS Cloud Image backing volume, uploaded from the
# checksum-verified local copy on the OpenTofu runner (scripts/fetch-cloud-image.sh).
resource "libvirt_volume" "ubuntu_base" {
  name = local.ubuntu_base_volume_name
  pool = libvirt_pool.homelab.name

  target = {
    format = {
      type = "qcow2"
    }
  }

  create = {
    content = {
      url = var.ubuntu_cloud_image_path
    }
  }
}

# Dedicated libvirt NAT network (Wi-Fi compatible, RFC 6762-safe .internal domain)
resource "libvirt_network" "k8s" {
  name      = var.network_name
  autostart = true

  bridge = {
    name = var.network_bridge_name
    stp  = "on"
  }

  domain = {
    name       = var.dns_domain
    local_only = "yes"
  }

  forward = {
    mode = "nat"
  }

  dns = {
    enable = "yes"
    host = [
      for node in values(local.all_nodes) : {
        ip = node.ip
        hostnames = [
          { hostname = node.name },
          { hostname = node.fqdn }
        ]
      }
    ]
  }

  ips = [
    {
      address = local.gateway_ip
      prefix  = local.network_prefix
      dhcp = {
        ranges = [
          {
            start = local.dhcp_start_ip
            end   = local.dhcp_end_ip
          }
        ]
        # Single source of truth for node addressing; guests use DHCP matched by MAC.
        hosts = [
          for node in values(local.all_nodes) : {
            mac  = node.mac
            name = node.name
            ip   = node.ip
          }
        ]
      }
    }
  ]
}

# Kubernetes Control Plane VM
module "control_plane" {
  source = "../../modules/libvirt_vm"

  name                = local.control_plane_node.name
  fqdn                = local.control_plane_node.fqdn
  role                = local.control_plane_node.role
  pool_name           = libvirt_pool.homelab.name
  base_volume_path    = libvirt_volume.ubuntu_base.path
  vcpu                = local.control_plane_node.vcpu
  memory_mib          = local.control_plane_node.memory_mib
  disk_gib            = local.control_plane_node.disk_gib
  network_name        = libvirt_network.k8s.name
  network_cidr        = var.network_cidr
  ipv4_address        = local.control_plane_node.ip
  mac_address         = local.control_plane_node.mac
  admin_username      = var.admin_username
  ssh_authorized_keys = var.ssh_authorized_keys
  timezone            = var.timezone
  autostart           = var.vm_autostart
  running             = var.vm_running
  wait_for_ip         = var.wait_for_ip
}

# Kubernetes Worker VMs (configurable count via worker_count)
module "workers" {
  for_each = local.worker_nodes
  source   = "../../modules/libvirt_vm"

  name                = each.value.name
  fqdn                = each.value.fqdn
  role                = each.value.role
  pool_name           = libvirt_pool.homelab.name
  base_volume_path    = libvirt_volume.ubuntu_base.path
  vcpu                = each.value.vcpu
  memory_mib          = each.value.memory_mib
  disk_gib            = each.value.disk_gib
  network_name        = libvirt_network.k8s.name
  network_cidr        = var.network_cidr
  ipv4_address        = each.value.ip
  mac_address         = each.value.mac
  admin_username      = var.admin_username
  ssh_authorized_keys = var.ssh_authorized_keys
  timezone            = var.timezone
  autostart           = var.vm_autostart
  running             = var.vm_running
  wait_for_ip         = var.wait_for_ip
}
