locals {
  lab = jsondecode(file(var.lab_file))

  image_serial             = coalesce(var.ubuntu_cloud_image_serial, local.lab.ubuntu_cloud_image_serial)
  image_version            = local.lab.ubuntu_cloud_image_version
  image_arch               = local.lab.ubuntu_cloud_image_arch
  mac_prefix               = local.lab.mac_prefix
  worker_count             = coalesce(var.worker_count, local.lab.worker_count)
  control_plane_memory_mib = coalesce(var.control_plane_memory_mib, local.lab.control_plane_memory_mib)
  worker_memory_mib        = coalesce(var.worker_memory_mib, local.lab.worker_memory_mib)
  max_total_vm_memory_mib  = coalesce(var.max_total_vm_memory_mib, local.lab.max_total_vm_memory_mib)

  network_prefix = tonumber(split("/", local.lab.vm_network_cidr)[1])
  gateway_ip     = local.lab.vm_gateway
  dhcp_start_ip  = local.lab.dhcp_range_start
  dhcp_end_ip    = local.lab.dhcp_range_end

  # Versioned name: a new image release or serial yields a new backing path, which forces
  # a planned replacement of all overlays instead of silently swapping their backing file.
  ubuntu_base_volume_name = "ubuntu-${local.image_version}-${local.image_arch}-${local.image_serial}.qcow2"

  # scripts/lab_render.py is the writer. These checks keep a hand-edited JSON from
  # diverging from the host-number rules (gateway .1, MAC octet == host number).
  addresses_match = (
    local.network_prefix == 24
    && local.lab.vm_gateway == cidrhost(local.lab.vm_network_cidr, 1)
    && local.lab.dhcp_range_start == cidrhost(local.lab.vm_network_cidr, local.lab.dhcp_host_start)
    && local.lab.dhcp_range_end == cidrhost(local.lab.vm_network_cidr, local.lab.dhcp_host_end)
    && local.lab.control_plane.ipv4 == cidrhost(local.lab.vm_network_cidr, local.lab.control_plane.hostnum)
    && local.lab.control_plane.mac == format("%s:%02d", local.mac_prefix, local.lab.control_plane.hostnum)
    && alltrue([
      for worker in local.lab.workers :
      worker.ipv4 == cidrhost(local.lab.vm_network_cidr, worker.hostnum)
      && worker.mac == format("%s:%02d", local.mac_prefix, worker.hostnum)
    ])
  )

  control_plane_node = {
    name       = local.lab.control_plane.name
    fqdn       = "${local.lab.control_plane.name}.${local.lab.vm_dns_domain}"
    role       = "control-plane"
    ip         = local.lab.control_plane.ipv4
    mac        = local.lab.control_plane.mac
    vcpu       = local.lab.control_plane_vcpu
    memory_mib = local.control_plane_memory_mib
    disk_gib   = local.lab.control_plane_disk_gib
  }

  worker_nodes = {
    for worker in slice(local.lab.workers, 0, local.worker_count) :
    worker.name => {
      name       = worker.name
      fqdn       = "${worker.name}.${local.lab.vm_dns_domain}"
      role       = "worker"
      ip         = worker.ipv4
      mac        = worker.mac
      vcpu       = local.lab.worker_vcpu
      memory_mib = local.worker_memory_mib
      disk_gib   = local.lab.worker_disk_gib
    }
  }

  all_nodes = merge(
    { (local.control_plane_node.name) = local.control_plane_node },
    local.worker_nodes
  )

  total_vm_memory_mib = local.control_plane_memory_mib + (local.worker_count * local.worker_memory_mib)
  total_vm_vcpu       = local.lab.control_plane_vcpu + (local.worker_count * local.lab.worker_vcpu)
  total_vm_disk_gib   = local.lab.control_plane_disk_gib + (local.worker_count * local.lab.worker_disk_gib)
}

# Storage pool for base cloud images, thin-provisioned VM overlays, and Cloud-Init ISOs
resource "libvirt_pool" "homelab" {
  name = local.lab.libvirt_pool_name
  type = "dir"

  target = {
    path = local.lab.libvirt_pool_path
  }

  lifecycle {
    precondition {
      condition     = local.addresses_match
      error_message = "lab JSON addresses do not match the host-number rules. Re-run scripts/lab.sh render."
    }

    precondition {
      condition = local.total_vm_memory_mib <= local.max_total_vm_memory_mib
      error_message = format(
        "Planned VM memory (%d MiB = %d MiB CP + %d * %d MiB workers) exceeds max_total_vm_memory_mib (%d MiB). Raise MAX_TOTAL_VM_MEMORY_MIB in lab.env or lower the guest memory. On the 7.5 GiB reference host, worker_count = 2 needs CONTROL_PLANE_MEMORY_MIB=2048 and WORKER_MEMORY_MIB=1792.",
        local.total_vm_memory_mib,
        local.control_plane_memory_mib,
        local.worker_count,
        local.worker_memory_mib,
        local.max_total_vm_memory_mib
      )
    }
  }
}

# Shared read-only Ubuntu cloud image backing volume, uploaded from the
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
      url = local.lab.ubuntu_cloud_image_path
    }
  }
}

# Dedicated libvirt NAT network (Wi-Fi compatible, RFC 6762-safe .internal domain)
resource "libvirt_network" "k8s" {
  name      = local.lab.libvirt_network_name
  autostart = true

  bridge = {
    name = local.lab.libvirt_bridge
    stp  = "on"
  }

  domain = {
    name       = local.lab.vm_dns_domain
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
  network_cidr        = local.lab.vm_network_cidr
  ipv4_address        = local.control_plane_node.ip
  mac_address         = local.control_plane_node.mac
  admin_username      = local.lab.admin_username
  ssh_authorized_keys = local.lab.ssh_authorized_keys
  timezone            = local.lab.timezone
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
  network_cidr        = local.lab.vm_network_cidr
  ipv4_address        = each.value.ip
  mac_address         = each.value.mac
  admin_username      = local.lab.admin_username
  ssh_authorized_keys = local.lab.ssh_authorized_keys
  timezone            = local.lab.timezone
  autostart           = var.vm_autostart
  running             = var.vm_running
  wait_for_ip         = var.wait_for_ip
}
