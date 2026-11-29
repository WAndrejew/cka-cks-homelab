# Offline plan-level tests; the mocked provider never contacts libvirt.
mock_provider "libvirt" {}

variables {
  lab_file = "testdata/lab.json"
}

run "default_topology_renders_expected_cloud_init" {
  command = plan

  assert {
    condition     = length(yamldecode(module.control_plane.cloud_init_user_data).users) == 1
    error_message = "user-data must define exactly one user (no implicit 'default' ubuntu user)."
  }

  assert {
    condition     = yamldecode(module.control_plane.cloud_init_user_data).users[0].name == jsondecode(file(var.lab_file)).admin_username
    error_message = "user-data must provision the administrative user from lab JSON."
  }

  assert {
    condition     = yamldecode(module.control_plane.cloud_init_user_data).ssh_pwauth == false
    error_message = "user-data must disable SSH password authentication."
  }

  assert {
    condition     = yamldecode(module.control_plane.cloud_init_network_config).ethernets.id0.dhcp4 == true
    error_message = "network-config must use DHCP so the libvirt reservation is the single source of truth."
  }

  assert {
    condition     = yamldecode(module.control_plane.cloud_init_network_config).ethernets.id0.match.macaddress == module.control_plane.mac_address
    error_message = "network-config must match the NIC by the reserved MAC address."
  }

  assert {
    condition = contains(
      [for host in libvirt_network.k8s.ips[0].dhcp.hosts : "${host.mac}=${host.ip}"],
      "52:54:00:20:00:11=10.20.0.11"
    )
    error_message = "DHCP reservation must map the control-plane MAC to 10.20.0.11."
  }

  assert {
    condition     = libvirt_volume.ubuntu_base.name == "ubuntu-26.04-amd64-20261108.qcow2"
    error_message = "Base volume name must embed the pinned image serial."
  }
}

run "two_workers_without_memory_reduction_are_rejected" {
  command = plan

  variables {
    worker_count = 2
  }

  expect_failures = [libvirt_pool.homelab]
}

run "two_workers_with_reduced_memory_fit_the_budget" {
  command = plan

  variables {
    worker_count             = 2
    control_plane_memory_mib = 2048
    worker_memory_mib        = 1792
  }

  assert {
    condition     = output.resource_budget_summary.total_memory_mib <= output.resource_budget_summary.max_allowed_memory_mib
    error_message = "Reduced two-worker topology must fit max_total_vm_memory_mib."
  }
}

run "invalid_image_serial_is_rejected" {
  command = plan

  variables {
    ubuntu_cloud_image_serial = "latest"
  }

  expect_failures = [var.ubuntu_cloud_image_serial]
}
