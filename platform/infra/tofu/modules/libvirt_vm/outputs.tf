output "id" {
  description = "Libvirt domain runtime ID."
  value       = libvirt_domain.vm.id
}

output "uuid" {
  description = "Libvirt domain UUID."
  value       = libvirt_domain.vm.uuid
}

output "name" {
  description = "Domain name."
  value       = libvirt_domain.vm.name
}

output "fqdn" {
  description = "Configured guest FQDN."
  value       = var.fqdn
}

output "role" {
  description = "Logical node role."
  value       = var.role
}

output "ipv4_address" {
  description = "Deterministic IPv4 address assigned to the VM."
  value       = var.ipv4_address
}

output "mac_address" {
  description = "MAC address assigned to the primary virtio NIC."
  value       = lower(var.mac_address)
}

output "vcpu" {
  description = "Allocated virtual CPUs."
  value       = var.vcpu
}

output "memory_mib" {
  description = "Allocated memory in MiB."
  value       = var.memory_mib
}

output "disk_gib" {
  description = "Thin-provisioned virtual disk capacity in GiB."
  value       = var.disk_gib
}

output "cloud_init_user_data" {
  description = "Rendered cloud-init user-data (currently public keys only; used by tofu test)."
  value       = local.user_data_rendered
  sensitive   = true
}

output "cloud_init_network_config" {
  description = "Rendered cloud-init network-config v2 (used by tofu test)."
  value       = local.network_config_rendered
  sensitive   = true
}

output "cloud_init_meta_data" {
  description = "Rendered cloud-init meta-data including the content-derived instance-id."
  value       = local.meta_data_rendered
  sensitive   = true
}

output "root_volume_path" {
  description = "Host path of the VM's thin-provisioned QCOW2 overlay volume."
  value       = libvirt_volume.root_disk.path
}
