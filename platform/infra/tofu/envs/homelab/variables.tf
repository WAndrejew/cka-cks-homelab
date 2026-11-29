variable "lab_file" {
  description = "JSON rendered by scripts/lab.sh from lab.env. Offline tests pass testdata/lab.json."
  type        = string
  default     = "../../../../config/lab.generated.json"
}

variable "ubuntu_cloud_image_serial" {
  description = "Optional override of the image serial in lab JSON. Null uses the rendered value."
  type        = string
  default     = null
  nullable    = true

  validation {
    condition     = var.ubuntu_cloud_image_serial == null || can(regex("^[0-9]{8}(\\.[0-9]+)?$", var.ubuntu_cloud_image_serial))
    error_message = "ubuntu_cloud_image_serial must look like YYYYMMDD or YYYYMMDD.N (e.g., 20261108)."
  }
}

variable "worker_count" {
  description = "Optional override of worker_count from lab JSON. Null uses the rendered value."
  type        = number
  default     = null
  nullable    = true

  validation {
    condition     = var.worker_count == null || (var.worker_count >= 0 && var.worker_count <= 2 && floor(var.worker_count) == var.worker_count)
    error_message = "worker_count must be 0, 1, or 2 on the 7.5 GiB physical host."
  }
}

variable "control_plane_memory_mib" {
  description = "Optional override of control-plane memory (MiB) from lab JSON."
  type        = number
  default     = null
  nullable    = true

  validation {
    condition     = var.control_plane_memory_mib == null || (var.control_plane_memory_mib >= 1024 && var.control_plane_memory_mib <= 6144)
    error_message = "control_plane_memory_mib must be between 1024 and 6144 when set."
  }
}

variable "worker_memory_mib" {
  description = "Optional override of per-worker memory (MiB) from lab JSON."
  type        = number
  default     = null
  nullable    = true

  validation {
    condition     = var.worker_memory_mib == null || (var.worker_memory_mib >= 1024 && var.worker_memory_mib <= 6144)
    error_message = "worker_memory_mib must be between 1024 and 6144 when set."
  }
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
  description = "Wait for each VM to obtain its reserved DHCP lease within the VM network during apply."
  type        = bool
  default     = true
}
