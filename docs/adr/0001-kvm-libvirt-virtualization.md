# ADR-0001: Use KVM/QEMU and Libvirt for Full Virtualization

- **Status:** Accepted (user decision, 2026-11-28)
- **Date:** 2026-11-28

## Context

The homelab runs on a single physical host (`Lenovo Yoga 720-13IKB`, Intel Core i7-8550U 4C/8T, `7.5 GiB` usable RAM, 256 GB NVMe SSD (`238.5 GiB` usable), Ubuntu 26.04.1 LTS) to prepare for the Linux Foundation **CKA** and **CKS** certifications.

We must choose how to isolate and run multi-node Kubernetes topologies on this constrained hardware:

1. Containerized Kubernetes-in-Docker (`kind`, `k3d`, `minikube --driver=docker`).
2. Bare-metal single-node installation directly on the physical host.
3. Full hardware-assisted virtualization using Linux **KVM / QEMU / libvirt**.

## Decision

Use **KVM / QEMU managed via `libvirt`** (`qemu:///system`) running Ubuntu 26.04 LTS Cloud Image virtual machines, contingent upon enabling Intel VT-x (`vmx`) in the host UEFI BIOS and operating the host in headless `multi-user.target` mode.

## Alternatives & Trade-offs

- **Container-based clusters (`kind` / `k3d`):**
  - *Pros:* Lower memory overhead (~400–600 MiB saved vs. separate guest kernels); works even without BIOS VT-x.
  - *Cons:* Shares the host kernel and cgroup hierarchy, distorting CKS security exercises (AppArmor, seccomp, kernel module hardening, Falco eBPF/kmod behavior) and CKA systemd/node/disk troubleshooting.
- **Bare-metal single-node Kubernetes:**
  - *Pros:* Zero hypervisor overhead.
  - *Cons:* Cannot practice multi-node scheduling, worker `cordon`/`drain`, `kubeadm join`, node-level network policies across hosts, or clean VM snapshot rollbacks after destructive drills.
- **KVM / QEMU / libvirt (Selected Candidate):**
  - *Pros:* True per-node Linux kernel, `systemd`, `containerd`, `kubelet`, virtual block devices, and fast `qcow2` snapshot/revert workflows matching the real CKA/CKS exam environment.
  - *Cons:* Requires BIOS VT-x (`/dev/kvm`) and consumes ~1.2–1.4 GiB combined host + hypervisor RAM, limiting concurrent VMs to `1 CP + 1 Worker` (`2560 MiB` each) by default on `7.5 GiB` physical RAM.

## Consequences

- Intel VT-x (`vmx`) and `/dev/kvm` availability become hard blockers in the Post-Installation Integration Gate.
- The physical host must default to headless `multi-user.target` (saving ~1.2–1.5 GiB vs. GNOME desktop) with optional host-only `zram` (`vm.swappiness=10`) for OOM safety.
- Virtual disks must use thin-provisioned `qcow2` overlays backed by a single base cloud image.
