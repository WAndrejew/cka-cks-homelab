output "network_summary" {
  description = "Provisioned libvirt NAT network metadata."
  value = {
    name       = libvirt_network.k8s.name
    bridge     = local.lab.libvirt_bridge
    cidr       = local.lab.vm_network_cidr
    gateway    = local.gateway_ip
    dns_domain = local.lab.vm_dns_domain
  }
}

output "storage_pool" {
  description = "Provisioned libvirt storage pool metadata."
  value = {
    name = libvirt_pool.homelab.name
    path = local.lab.libvirt_pool_path
    uuid = libvirt_pool.homelab.uuid
  }
}

output "control_plane" {
  description = "Control-plane virtual machine details."
  value = {
    name             = module.control_plane.name
    fqdn             = module.control_plane.fqdn
    ipv4_address     = module.control_plane.ipv4_address
    mac_address      = module.control_plane.mac_address
    vcpu             = module.control_plane.vcpu
    memory_mib       = module.control_plane.memory_mib
    disk_gib         = module.control_plane.disk_gib
    root_volume_path = module.control_plane.root_volume_path
  }
}

output "workers" {
  description = "Map of provisioned worker virtual machine details."
  value = {
    for name, worker in module.workers : name => {
      name             = worker.name
      fqdn             = worker.fqdn
      ipv4_address     = worker.ipv4_address
      mac_address      = worker.mac_address
      vcpu             = worker.vcpu
      memory_mib       = worker.memory_mib
      disk_gib         = worker.disk_gib
      root_volume_path = worker.root_volume_path
    }
  }
}

output "resource_budget_summary" {
  description = "Aggregated VM compute, memory, and thin-provisioned disk allocations."
  value = {
    node_count             = 1 + local.worker_count
    total_vcpu             = local.total_vm_vcpu
    total_memory_mib       = local.total_vm_memory_mib
    max_allowed_memory_mib = local.max_total_vm_memory_mib
    total_virtual_disk_gib = local.total_vm_disk_gib
  }
}

output "ssh_proxyjump_examples" {
  description = "Convenience SSH commands from the workstation via the lab.env SSH alias."
  value = merge(
    {
      (module.control_plane.name) = "ssh -J ${local.lab.ssh_alias} ${local.lab.admin_username}@${module.control_plane.ipv4_address}"
    },
    {
      for name, worker in module.workers :
      name => "ssh -J ${local.lab.ssh_alias} ${local.lab.admin_username}@${worker.ipv4_address}"
    }
  )
}
