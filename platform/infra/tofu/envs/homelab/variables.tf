variable "libvirt_uri" {
  description = "Provider connection URI. 'sshcmd' is a dmacvicar/libvirt transport that uses the system ssh binary and ~/.ssh/config alias 'homelab'; it is not valid for virsh."
  type        = string
  default     = "qemu+sshcmd://wand@homelab/system"
}

variable "pool_name" {
  description = "Name of the libvirt directory storage pool."
  type        = string
  default     = "homelab"
}

variable "pool_path" {
  description = "Filesystem directory on the physical hypervisor backing the libvirt storage pool."
  type        = string
  default     = "/var/lib/libvirt/pools/homelab"
}

variable "ubuntu_cloud_image_serial" {
  description = "Ubuntu 26.04 LTS cloud image release serial (directory releases/resolute/release-<serial> on cloud-images.ubuntu.com); part of the base volume name."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{8}(\\.[0-9]+)?$", var.ubuntu_cloud_image_serial))
    error_message = "ubuntu_cloud_image_serial must look like YYYYMMDD or YYYYMMDD.N (e.g., 20261108)."
  }
}

variable "ubuntu_cloud_image_path" {
  description = "Absolute path ON THE OPENTOFU RUNNER (WSL2) to the verified image printed by scripts/fetch-cloud-image.sh; the provider uploads it to the pool."
  type        = string

  validation {
    condition     = startswith(var.ubuntu_cloud_image_path, "/") && endswith(var.ubuntu_cloud_image_path, ".img")
    error_message = "ubuntu_cloud_image_path must be an absolute local path to the downloaded .img file."
  }
}

variable "network_name" {
  description = "Name of the dedicated libvirt NAT virtual network."
  type        = string
  default     = "k8s-homelab"
}

variable "network_bridge_name" {
  description = "Host Linux bridge interface created by libvirt (must match Ansible UFW rules)."
  type        = string
  default     = "virbr-k8s"
}

variable "network_cidr" {
  description = "IPv4 CIDR for the libvirt NAT network (pending collision verification on Integration Gate)."
  type        = string
  default     = "10.20.0.0/24"

  validation {
    condition     = can(cidrhost(var.network_cidr, 1)) && tonumber(split("/", var.network_cidr)[1]) == 24
    error_message = "network_cidr must be a valid IPv4 /24 CIDR block (e.g., 10.20.0.0/24)."
  }
}

variable "dns_domain" {
  description = "Internal DNS domain for libvirt dnsmasq and guest FQDNs (avoid .local mDNS conflicts)."
  type        = string
  default     = "homelab.internal"
}

variable "admin_username" {
  description = "Administrative Linux account created by Cloud-Init inside each VM."
  type        = string
  default     = "wand"
}

variable "ssh_authorized_keys" {
  description = "List of SSH public keys injected into admin_username on all VMs."
  type        = list(string)

  validation {
    condition     = length(var.ssh_authorized_keys) > 0 && alltrue([for k in var.ssh_authorized_keys : length(trimspace(k)) > 0])
    error_message = "Provide at least one SSH public key in ssh_authorized_keys via terraform.tfvars."
  }
}

variable "timezone" {
  description = "Timezone configured inside all guest VMs."
  type        = string
  default     = "Europe/Berlin"
}

variable "vm_name_prefix" {
  description = "Naming prefix applied to control plane and worker nodes."
  type        = string
  default     = "k8s"
}

# ---------------------------------------------------------------------------
# Compute & Memory Resource Budget (Physical Host Ceiling: 7.5 GiB Usable RAM)
# ---------------------------------------------------------------------------

variable "control_plane_vcpu" {
  description = "vCPU count for the Kubernetes control-plane VM."
  type        = number
  default     = 2
}

variable "control_plane_memory_mib" {
  description = "Memory allocation in MiB for the Kubernetes control-plane VM."
  type        = number
  default     = 2560
}

variable "control_plane_disk_gib" {
  description = "Thin-provisioned virtual disk size in GiB for the control-plane VM."
  type        = number
  default     = 30
}

variable "worker_count" {
  description = "Number of Kubernetes worker VMs to provision (default 1; >1 requires adjusting per-VM memory)."
  type        = number
  default     = 1

  validation {
    condition     = var.worker_count >= 0 && var.worker_count <= 2 && floor(var.worker_count) == var.worker_count
    error_message = "worker_count must be 0, 1, or 2 on the 7.5 GiB physical host."
  }
}

variable "worker_vcpu" {
  description = "vCPU count per Kubernetes worker VM."
  type        = number
  default     = 2
}

variable "worker_memory_mib" {
  description = "Memory allocation in MiB per Kubernetes worker VM."
  type        = number
  default     = 2560
}

variable "worker_disk_gib" {
  description = "Thin-provisioned virtual disk size in GiB per worker VM."
  type        = number
  default     = 40
}

variable "max_total_vm_memory_mib" {
  description = "Hard ceiling on combined guest RAM (MiB) to preserve >= ~2 GiB for the 7.5 GiB headless host + QEMU overhead."
  type        = number
  default     = 5632

  validation {
    condition     = var.max_total_vm_memory_mib >= 2048 && var.max_total_vm_memory_mib <= 6144
    error_message = "max_total_vm_memory_mib must stay between 2048 and 6144 MiB on a 7.5 GiB physical host."
  }
}

variable "vm_autostart" {
  description = "Whether libvirt automatically starts Kubernetes VMs when the physical host boots."
  type        = bool
  default     = false
}

variable "vm_running" {
  description = "Desired power state for provisioned VMs."
  type        = bool
  default     = true
}

variable "wait_for_ip" {
  description = "Wait for each VM to obtain its reserved DHCP lease within network_cidr during apply."
  type        = bool
  default     = true
}
