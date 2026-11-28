variable "name" {
  description = "Unique virtual machine and hostname identifier."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$", var.name))
    error_message = "VM name must be a valid RFC 1123 lowercase hostname label."
  }
}

variable "fqdn" {
  description = "Fully qualified domain name configured via Cloud-Init."
  type        = string
}

variable "role" {
  description = "Logical node role label (e.g., control-plane, worker)."
  type        = string
}

variable "pool_name" {
  description = "Name of the target libvirt storage pool."
  type        = string
}

variable "base_volume_path" {
  description = "Filesystem path of the read-only backing QCOW2 cloud image volume."
  type        = string
}

variable "vcpu" {
  description = "Number of virtual CPUs allocated to the domain."
  type        = number

  validation {
    condition     = var.vcpu >= 1 && var.vcpu <= 8 && floor(var.vcpu) == var.vcpu
    error_message = "vcpu must be an integer between 1 and 8 (physical host has 4 cores / 8 threads)."
  }
}

variable "memory_mib" {
  description = "Guest RAM allocation in MiB."
  type        = number

  validation {
    condition     = var.memory_mib >= 1024 && var.memory_mib <= 6144 && floor(var.memory_mib) == var.memory_mib
    error_message = "memory_mib must be an integer between 1024 and 6144 MiB."
  }
}

variable "disk_gib" {
  description = "Thin-provisioned virtual root disk capacity in GiB."
  type        = number

  validation {
    condition     = var.disk_gib >= 15 && var.disk_gib <= 150 && floor(var.disk_gib) == var.disk_gib
    error_message = "disk_gib must be an integer between 15 and 150 GiB."
  }
}

variable "network_name" {
  description = "Name of the libvirt virtual network to attach."
  type        = string
}

variable "network_cidr" {
  description = "IPv4 CIDR of the attached libvirt network (used for wait_for_ip filtering)."
  type        = string
}

variable "ipv4_address" {
  description = "IPv4 address reserved for mac_address in the caller's libvirt DHCP host reservations (reported as output)."
  type        = string
}

variable "mac_address" {
  description = "Deterministic unicast MAC address (52:54:00:xx:xx:xx) matching libvirt DHCP reservation."
  type        = string

  validation {
    condition     = can(regex("^52:54:00:[0-9a-fA-F]{2}:[0-9a-fA-F]{2}:[0-9a-fA-F]{2}$", var.mac_address))
    error_message = "mac_address must use the QEMU/KVM locally administered prefix 52:54:00:xx:xx:xx."
  }
}

variable "admin_username" {
  description = "Administrative Linux user provisioned by Cloud-Init."
  type        = string
}

variable "ssh_authorized_keys" {
  description = "Non-empty list of SSH public keys authorized for admin_username."
  type        = list(string)

  validation {
    condition     = length(var.ssh_authorized_keys) > 0 && alltrue([for k in var.ssh_authorized_keys : length(trimspace(k)) > 0])
    error_message = "At least one non-empty SSH public key must be provided in ssh_authorized_keys."
  }
}

variable "timezone" {
  description = "Guest OS timezone configured by Cloud-Init."
  type        = string
  default     = "Europe/Berlin"
}

variable "autostart" {
  description = "Whether libvirt should automatically start the domain on host boot."
  type        = bool
  default     = false
}

variable "running" {
  description = "Whether the domain should be started after creation."
  type        = bool
  default     = true
}

variable "wait_for_ip" {
  description = "Whether OpenTofu should wait for a libvirt DHCP lease in network_cidr on creation."
  type        = bool
  default     = true
}

variable "wait_for_ip_timeout" {
  description = "Maximum seconds to wait for guest IP assignment when wait_for_ip is enabled."
  type        = number
  default     = 180
}
