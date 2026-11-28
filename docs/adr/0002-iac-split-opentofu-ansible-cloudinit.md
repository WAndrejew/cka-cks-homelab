# ADR-0002: Split IaC Across OpenTofu, Cloud-Init, and Ansible

- **Status:** Accepted (user decision, 2026-11-28)
- **Date:** 2026-11-28

## Context

Provisioning and configuring both a brownfield/reinstalled physical hypervisor and ephemeral Kubernetes VMs requires clear separation of concerns without vendor lock-in or overlapping tool responsibilities.

## Decision

Adopt a three-part open-source Infrastructure as Code stack:

1. **Ansible** for physical hypervisor configuration (`common`, `headless`, `power_management`, `ssh_firewall`, `kvm_libvirt`, `host_preflight`) and subsequent OS/node configuration.
2. **OpenTofu** (`1.13.x`) with provider **`dmacvicar/libvirt` (`= 0.9.9`, lock file tracked)** exclusively for declarative virtual resource lifecycle (storage pool, NAT network, base image & thin `qcow2` overlay volumes, `cidata` ISO volumes, and KVM domains).
3. **Cloud-Init (NoCloud v2)** rendered by OpenTofu templates solely for minimal first-boot VM initialization (hostname, admin user, SSH public key, swap disablement, `qemu-guest-agent`, and static/DHCP Netplan setup).

Primary execution runs remotely from **WSL2 (`Ubuntu`)** on the Windows management workstation over OpenSSH (`qemu+sshcmd://...` and Ansible SSH transport), while preserving compatibility with local execution on `homelab` (`qemu:///system`).

## Alternatives & Trade-offs

- **HashiCorp Terraform (BSL 1.1) vs. OpenTofu (MPL-2.0):** OpenTofu provides full HCL/provider parity under an open-source license aligned with repository engineering principles.
- **Ansible-only (`community.libvirt.virt`) vs. OpenTofu + Ansible:** Ansible excels at idempotent OS/package/service state, whereas OpenTofu tracks stateful VM/volume/network graphs and supports clean `plan` and `apply -replace` node rebuilds.
- **Heavy Cloud-Init provisioning vs. Minimal Cloud-Init + Ansible:** Embedding full Kubernetes bootstrap scripts in Cloud-Init makes debugging opaque and forces full VM recreation for configuration tweaks; keeping Cloud-Init minimal keeps VM boot fast and predictable.
- **`dmacvicar/libvirt` `v0.9.x` vs. legacy `v0.8.x`:** `v0.9.x` is a complete Terraform Plugin Framework rewrite generated from `libvirtxml` schemas with native Go ISO generation (`libvirt_cloudinit_disk`) and active maintenance, whereas `v0.8.x` relies on the deprecated SDKv2.

## Consequences

- HCL configurations must strictly conform to `dmacvicar/libvirt` `v0.9.x` schemas (no legacy `v0.8.x` blocks).
- `.terraform.lock.hcl` will be committed once initialized to guarantee deterministic provider checksums.
- No `provisioner "remote-exec"` or `local-exec` hacks are used inside OpenTofu; post-boot configuration belongs cleanly to Ansible or manual CKA/CKS exercises.
