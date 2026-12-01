# Architecture Decision Records (ADRs)

This directory records significant architectural and technology decisions for the Kubernetes Homelab in accordance with `.cursor/rules/10-project.mdc`.

## Lifecycle States

- **Proposed:** Candidate architecture decision documented for engineering review and pending post-install verification / explicit approval.
- **Accepted:** Approved and active standard for the repository.
- **Superseded:** Replaced by a newer ADR (linked explicitly).

## Index

| ID | Title | Status |
| :--- | :--- | :--- |
| [ADR-0001](0001-kvm-libvirt-virtualization.md) | Use KVM/QEMU and Libvirt for Full Virtualization | Accepted |
| [ADR-0002](0002-iac-split-opentofu-ansible-cloudinit.md) | Split IaC Across OpenTofu, Cloud-Init, and Ansible | Accepted |
| [ADR-0003](0003-libvirt-nat-network-on-wifi-host.md) | Use Dedicated Libvirt NAT Networking on Wi-Fi Host | Accepted |
| [ADR-0004](0004-kubernetes-stack-kubeadm-containerd-calico.md) | Use kubeadm, containerd, and Calico on Kubernetes v1.37 (CNI part superseded by ADR-0006) | Accepted |
| [ADR-0005](0005-wsl2-native-working-copy-and-pinned-toolchain.md) | Operate from a WSL2-Native Working Copy with a Pinned User-Space Toolchain | Accepted |
| [ADR-0006](0006-cilium-cni-plugin.md) | Use Cilium as the CNI Plugin | Accepted |
| [ADR-0007](0007-passwordless-sudo-on-lab-guests.md) | Passwordless sudo for the Administrative User on Lab Guests | Accepted |
| [ADR-0008](0008-setup-container.md) | Run the lab setup from a container | Accepted |
| [ADR-0009](0009-deny-guest-forwarding-into-home-lan.md) | Deny Guest Forwarding into the Home LAN | Accepted |
| [ADR-0010](0010-manual-host-power-on.md) | Power On the Hypervisor Manually | Accepted |
