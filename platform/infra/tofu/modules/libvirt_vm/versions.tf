terraform {
  required_version = ">= 1.8.0"

  required_providers {
    libvirt = {
      source = "dmacvicar/libvirt"
      # Pre-1.0 provider with breaking schema changes between patch releases.
      version = ">= 0.9.9, < 0.10.0"
    }
  }
}
