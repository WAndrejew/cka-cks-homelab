# Project Context

## Overview

This repository defines the Infrastructure as Code (IaC) and operational documentation for a local Kubernetes homelab dedicated to **Certified Kubernetes Administrator (CKA)** and **Certified Kubernetes Security Specialist (CKS)** exam preparation.

- **Infrastructure Context:** Brownfield physical laptop hardware repurposed as a dedicated local headless hypervisor (`homelab`), currently undergoing a fresh Ubuntu 26.04.1 LTS installation across its full 256 GB SSD (`238.5 GiB` usable).
- **Repository Context:** Greenfield Git repository acting as the single source of truth for host configuration, virtual machine provisioning, quality gates, and operational runbooks.

## Core Objectives

1. **Reproducible Local Infrastructure:** Provision and rebuild virtualized Kubernetes nodes deterministically using OpenTofu, Cloud-Init, and Ansible without cloud costs or external internet exposure.
2. **Exam-Realistic Kubernetes Environment:** Match the upstream Linux Foundation exam stack (`kubeadm`, `kubelet`, `kubectl`, `containerd`, `systemd`, Linux kernel security primitives, and `NetworkPolicy`-capable CNI) targeting **Kubernetes `v1.37`** (proposed candidate aligned with November 2026 CKA/CKS exam environments).
3. **Low Operational Overhead:** Follow KISS, DRY, and strict separation of concerns—avoiding enterprise-heavy control planes or unnecessary abstractions that consume scarce host memory.

## Hard Constraints

- **Physical Memory Ceiling (7.5 GiB Usable RAM):** The Lenovo Yoga 720-13IKB has 8 GB nominal (~7.5 GiB usable) soldered RAM. Host OS services, QEMU/KVM overhead, and all guest VMs must fit safely within this envelope without triggering host OOM kills.
- **Mobile U-Series CPU & Laptop Chassis:** Intel Core i7-8550U (4 cores / 8 threads, 15W TDP) in a convertible laptop chassis. Thermal management (`thermald`) must remain active, and lid-close / idle suspend behavior must be disabled for reliable headless operation.
- **Wi-Fi-Only Physical Uplinks:** The host connects to a local FRITZ!Box WLAN via an Intel Wireless 8265/8275 adapter (`wlp63s0`) with no built-in Ethernet NIC. Standard IEEE 802.11 client mode prohibits native Layer-2 bridging (`br0`) onto the home LAN.
- **Local-Only Exposure:** No public ingress, port forwarding from the internet, or public DNS records are required or desired.
- **Windows + WSL2 Workstation:** Day-to-day engineering happens from a Windows 11 workstation using WSL2 (`Ubuntu`) over OpenSSH to `homelab`, from a WSL2 ext4 working copy with a pinned user-space toolchain (ADR-0005).

## Certification Strategy: Automation vs. Manual Practice Boundary

A central design principle of this project is **automating tedious plumbing while preserving exam-relevant manual administration**:

- **Automated via IaC (Ansible + OpenTofu + Cloud-Init):**
  - Physical hypervisor hardening (SSH, UFW, headless `multi-user.target`, lid/suspend inhibition, host `zram` OOM buffer, KVM/libvirt packages, storage pool, and NAT network).
  - Virtual machine lifecycle (thin-provisioned QCOW2 disks from Ubuntu 26.04 LTS Cloud Images, CPU/RAM sizing, libvirt DHCP reservations as the single addressing source, SSH key injection via Cloud-Init).
  - Optional baseline node preparation (kernel modules `overlay`/`br_netfilter`, Kubernetes `sysctl` flags, `swapoff`, `containerd` with `SystemdCgroup = true`, and pinned `kubeadm`/`kubelet`/`kubectl`/`cri-tools` packages).
- **Intentionally Preserved for Manual Practice / Explicit Opt-In:**
  - `kubeadm init` and `kubeadm join` workflows, token/discovery-hash generation, and kubeconfig setup.
  - CNI installation, inspection, and `NetworkPolicy` enforcement drills.
  - Control-plane and worker minor version upgrades (`kubeadm upgrade`), node `cordon`/`drain`, and `etcd` snapshot backup & restore.
  - CKS hardening tasks (API server audit logging, Pod Security Admission, AppArmor/seccomp profiles, runtime security with Falco, image/SBOM scanning with Trivy, RBAC least-privilege troubleshooting).

## Verification Discipline

Because the physical host is being reinstalled while this repository foundation is engineered offline:

- Data captured prior to reinstallation (kept in local, unpublished notes) is treated strictly as a **historical baseline** (valid for immutable hardware attributes, invalid for OS/disk/BIOS state).
- Post-reinstallation parameters (full-SSD partition layout, BIOS VT-x / `/dev/kvm` availability, DHCP IP/SSH alias `homelab`, and `10.20.0.0/24` subnet non-collision) are tracked as **planning assumptions** until confirmed by the **Integration Gate** (`docs/deployment.md`).
