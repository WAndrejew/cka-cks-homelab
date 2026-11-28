locals {
  disk_capacity_bytes = var.disk_gib * 1024 * 1024 * 1024

  # yamlencode guarantees syntactically valid YAML regardless of input content.
  user_data_rendered = "#cloud-config\n${yamlencode({
    hostname         = var.name
    fqdn             = var.fqdn
    manage_etc_hosts = true
    timezone         = var.timezone
    # Kubernetes requirement: no swap inside guest nodes
    swap = {
      size = 0
    }
    users = [
      {
        name                = var.admin_username
        gecos               = "Homelab Administrator"
        groups              = ["adm", "sudo"]
        shell               = "/bin/bash"
        sudo                = "ALL=(ALL) NOPASSWD:ALL"
        lock_passwd         = true
        ssh_authorized_keys = [for key in var.ssh_authorized_keys : trimspace(key)]
      }
    ]
    ssh_pwauth      = false
    disable_root    = true
    package_update  = true
    package_upgrade = false
    packages        = ["qemu-guest-agent", "ca-certificates", "curl"]
    growpart = {
      mode                     = "auto"
      devices                  = ["/"]
      ignore_growroot_disabled = false
    }
    runcmd = [
      ["systemctl", "enable", "--now", "qemu-guest-agent.service"],
      ["swapoff", "-a"],
    ]
  })}"

  # Addressing is owned by the libvirt DHCP reservation (MAC -> IP) of the attached network.
  network_config_rendered = yamlencode({
    version = 2
    ethernets = {
      id0 = {
        match = {
          macaddress = lower(var.mac_address)
        }
        "set-name" = "eth0"
        dhcp4      = true
        dhcp6      = false
      }
    }
  })

  # A changed instance-id makes cloud-init re-run per-instance modules on the next boot.
  cloud_init_digest = substr(sha256("${local.user_data_rendered}${local.network_config_rendered}"), 0, 12)

  meta_data_rendered = yamlencode({
    "instance-id"    = "${var.name}-${local.cloud_init_digest}"
    "local-hostname" = var.name
  })
}

# Thin-provisioned copy-on-write QCOW2 root disk backed by shared Ubuntu cloud image
resource "libvirt_volume" "root_disk" {
  name       = "${var.name}-root.qcow2"
  pool       = var.pool_name
  capacity   = local.disk_capacity_bytes
  allocation = 0

  target = {
    format = {
      type = "qcow2"
    }
  }

  backing_store = {
    path = var.base_volume_path
    format = {
      type = "qcow2"
    }
  }
}

# Generate NoCloud cidata ISO locally via provider's native Go ISO writer
resource "libvirt_cloudinit_disk" "cidata" {
  name           = "${var.name}-cidata"
  user_data      = local.user_data_rendered
  meta_data      = local.meta_data_rendered
  network_config = local.network_config_rendered
}

# Upload generated cidata ISO into the target libvirt storage pool.
# The provider reports the target format as "iso" for create.content volumes (dmacvicar/libvirt 0.9.9);
# declaring "raw" here causes an "inconsistent result after apply" error.
resource "libvirt_volume" "cidata_iso" {
  name = "${var.name}-cidata.iso"
  pool = var.pool_name

  target = {
    format = {
      type = "iso"
    }
  }

  create = {
    content = {
      url = libvirt_cloudinit_disk.cidata.path
    }
  }
}

# KVM virtual machine definition (dmacvicar/libvirt v0.9.9 schema)
resource "libvirt_domain" "vm" {
  name        = var.name
  description = "Homelab Kubernetes ${var.role} node (${var.fqdn})"
  type        = "kvm"

  vcpu                = var.vcpu
  memory              = var.memory_mib
  memory_unit         = "MiB"
  current_memory      = var.memory_mib
  current_memory_unit = "MiB"

  autostart = var.autostart
  running   = var.running

  cpu = {
    mode = "host-passthrough"
  }

  features = {
    acpi = true
  }

  os = {
    type         = "hvm"
    type_arch    = "x86_64"
    type_machine = "q35"
    boot_devices = [
      {
        dev = "hd"
      }
    ]
  }

  devices = {
    disks = [
      {
        device = "disk"
        driver = {
          name    = "qemu"
          type    = "qcow2"
          discard = "unmap"
        }
        source = {
          volume = {
            pool   = libvirt_volume.root_disk.pool
            volume = libvirt_volume.root_disk.name
          }
        }
        target = {
          dev = "vda"
          bus = "virtio"
        }
      },
      {
        device = "cdrom"
        driver = {
          name = "qemu"
          type = "raw"
        }
        source = {
          volume = {
            pool   = libvirt_volume.cidata_iso.pool
            volume = libvirt_volume.cidata_iso.name
          }
        }
        target = {
          dev = "sda"
          bus = "sata"
        }
      }
    ]

    interfaces = [
      {
        mac = {
          address = lower(var.mac_address)
        }
        model = {
          type = "virtio"
        }
        source = {
          network = {
            network = var.network_name
          }
        }
        wait_for_ip = var.running && var.wait_for_ip ? {
          network = var.network_cidr
          source  = "lease"
          timeout = var.wait_for_ip_timeout
        } : null
      }
    ]

    consoles = [
      {
        target = {
          type = "serial"
          port = 0
        }
      }
    ]

    channels = [
      {
        source = {
          unix = {
            mode = "bind"
          }
        }
        target = {
          virt_io = {
            name = "org.qemu.guest_agent.0"
          }
        }
      }
    ]

    rngs = [
      {
        model = "virtio"
        backend = {
          random = "/dev/urandom"
        }
      }
    ]
  }
}
