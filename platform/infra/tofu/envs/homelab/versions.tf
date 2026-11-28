terraform {
  required_version = ">= 1.13.0, < 1.14.0"

  required_providers {
    libvirt = {
      source = "dmacvicar/libvirt"
      # Exact pin: schema verified against v0.9.9; upgrades require re-verification.
      version = "= 0.9.9"
    }
  }
}
