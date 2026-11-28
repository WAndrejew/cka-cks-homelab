# Kubernetes Homelab (CKA & CKS Preparation)

Reproducible local Kubernetes homelab engineered with **KVM/libvirt**, **OpenTofu**, **Cloud-Init**, **Ansible**, and **`kubeadm`** on a single Ubuntu 26.04.1 LTS host, designed specifically for **Certified Kubernetes Administrator (CKA)** and **Certified Kubernetes Security Specialist (CKS)** practice.

> **Current Status (2026-11-28): Phases 1–2 applied, Phase 3 node prerequisites applied**
>
> The physical hypervisor (`homelab`, Lenovo Yoga 720-13IKB, Ubuntu 26.04.1 LTS) hosts two KVM guests, `k8s-cp-01` and `k8s-wk-01`. Both have containerd, `kubelet`, `kubeadm` and `kubectl` `1.37.3` installed and held. `kubeadm init` and `join` have **not** been run yet; they are the next manual exercise. See [`docs/roadmap.md`](docs/roadmap.md) for the verified state of each phase.

## Purpose

This repository builds a reproducible local Kubernetes lab on one small physical host.

1. **Automate the infrastructure:** host setup, VMs, OS prerequisites, container runtime and Kubernetes packages are defined as code, so a rebuild produces the same result.
2. **Keep cluster operations manual:** `kubeadm init`/`join`, CNI setup, upgrades, `etcd` backup and restore, and security drills are run by hand. Those steps are the practice for the CKA and CKS exams.

It is not a production platform. It also does not contain solutions to exam tasks.

## Design Objectives

- **Certification Fidelity:** Full virtual machines (`KVM`/`QEMU`) running `systemd`, `containerd` (`cgroup v2`), `kubeadm`, and Cilium CNI aligned with the Linux Foundation CKA/CKS exam environment (Kubernetes `v1.37` candidate).
- **Separation of Automation & Learning:** Infrastructure provisioning (host setup, VM lifecycle, OS prerequisites) is automated via Ansible and OpenTofu, whereas cluster operations (`kubeadm init`/`join`, upgrades, `etcd` backup/restore, security hardening drills) remain intentionally accessible for hands-on practice.
- **Resource Discipline:** Engineered around a strict **7.5 GiB physical RAM ceiling** (`1` control plane + `1` worker at `2560 MiB` each by default, thin-provisioned QCOW2 disks, headless hypervisor target, and OpenTofu memory-budget guardrails).
- **Wi-Fi Host Compatibility:** Dedicated libvirt NAT network (`10.20.0.0/24`, `homelab.internal`) avoiding unsupported IEEE 802.11 client-mode L2 bridging.

## Control Plane & Execution Model

```text
+------------------------------------------+         SSH / qemu+sshcmd://
| Management Workstation (Windows + WSL2)  | -----------------------------------> +------------------------------------------+
| - Git, OpenTofu, Ansible, Linter Suite   |                                      | Physical Host: homelab (Ubuntu 26.04.1)  |
| - ProxyJump / SSH Port Forwarding        |                                      | - Headless multi-user.target + zram      |
+------------------------------------------+                                      | - UFW + Hardened OpenSSH + Power Policy  |
                                                                                  | - KVM / QEMU / libvirtd                  |
                                                                                  |   +------------------------------------+ |
                                                                                  |   | Libvirt NAT: virbr-k8s             | |
                                                                                  |   | Subnet: 10.20.0.0/24               | |
                                                                                  |   | - k8s-cp-01 (10.20.0.11, 2.5 GiB)  | |
                                                                                  |   | - k8s-wk-01 (10.20.0.21, 2.5 GiB)  | |
                                                                                  |   | - [optional k8s-wk-02 w/ rebudget] | |
                                                                                  |   +------------------------------------+ |
                                                                                  +------------------------------------------+
```

## Repository Structure

```text
.
├── .cursor/rules/          # Global, project, and scoped IaC/K8s AI engineering rules
├── docs/                   # Persistent project context, architecture, runbooks, and ADRs
│   ├── adr/                # Architecture Decision Records
│   ├── architecture.md     # Layered target architecture and resource/network design
│   ├── context.md          # Project scope, constraints, and certification boundaries
│   ├── deployment.md       # Integration Gate and step-by-step operational workflow
│   ├── inventory.md        # Historical verified hardware vs. pending post-install assumptions
│   ├── recovery.md         # Rollback, lockout recovery, VM snapshot, and reset runbooks
│   └── roadmap.md          # Phased implementation roadmap and readiness gates
├── installer/autoinstall/  # Ubuntu autoinstall profile for the host reinstallation
├── platform/infra/         # Infrastructure as Code
│   ├── ansible/            # Host foundation, preflight and Kubernetes node configuration management
│   │   ├── inventories/    # Environment inventory and group variables
│   │   ├── playbooks/      # Preflight, host-foundation and Kubernetes node playbooks
│   │   └── roles/          # Idempotent FQCN roles (preflight, common, headless, power, ssh/ufw, kvm, k8s node)
│   └── tofu/               # Declarative KVM/libvirt VM provisioning (dmacvicar/libvirt v0.9.x)
│       ├── envs/homelab/   # Homelab environment root module, budget guardrails, outputs
│       └── modules/libvirt_vm/ # Reusable VM + thin QCOW2 + Cloud-Init v2 module
└── scripts/                # Offline quality gate, read-only preflight gate, toolchain and image fetch
```

## Key Documentation

1. [Project Context & Boundaries](docs/context.md)
2. [Hardware & System Inventory](docs/inventory.md)
3. [System & Network Architecture](docs/architecture.md)
4. [Implementation Roadmap](docs/roadmap.md)
5. [Architecture Decision Records (ADRs)](docs/adr/README.md)
6. [Deployment & Integration Gate Runbook](docs/deployment.md)
7. [Recovery & Reset Runbook](docs/recovery.md)

## Quick Offline Validation (WSL2 / Linux)

Work from a WSL2 ext4 working copy (see [ADR-0005](docs/adr/0005-wsl2-native-working-copy-and-pinned-toolchain.md)) and install the pinned toolchain first:

```bash
bash scripts/install-dev-toolchain.sh   # prerequisite: sudo apt-get install -y python3.12-venv
source ~/.venvs/homelab/bin/activate
export PATH="${HOME}/.local/bin:${PATH}"
tofu -chdir=platform/infra/tofu/envs/homelab init -backend=false
bash scripts/validate-offline.sh --strict
```

## Getting Started: Deploying the Lab

Read [`docs/deployment.md`](docs/deployment.md) before the first run. It holds the full runbook, including the read-only Integration Gate. The steps below are the short form.

**Prerequisites**
- A Linux host with Intel VT-x enabled in the UEFI/BIOS (`/dev/kvm` present).
- A management workstation with WSL2 (Ubuntu) and SSH key login to the host.
- An SSH alias `homelab` in `~/.ssh/config` on the workstation (see `docs/deployment.md` §1.3).

**Procedure**

Run every step with `--check`/`plan` first, review the output, and apply only afterwards.

1. **Validate the repository offline** (no host access needed): see *Quick Offline Validation* above.
2. **Set environment-specific values** (gitignored, never committed):
   ```bash
   cp platform/infra/ansible/inventories/homelab/host_vars/homelab.yml.example \
      platform/infra/ansible/inventories/homelab/host_vars/homelab.yml
   # edit ssh_firewall_ssh_source_cidr to your LAN
   ```
3. **Host foundation (Ansible, Phase 1):**
   ```bash
   cd platform/infra/ansible
   ansible-playbook playbooks/host-foundation.yml --check --diff --ask-become-pass
   ansible-playbook playbooks/host-foundation.yml --diff --ask-become-pass
   ```
4. **VM images and provisioning (OpenTofu, Phase 2):**
   ```bash
   bash scripts/fetch-cloud-image.sh 20261108
   cp platform/infra/tofu/envs/homelab/terraform.tfvars.example platform/infra/tofu/envs/homelab/terraform.tfvars
   # add your SSH public key and the image path printed above
   tofu -chdir=platform/infra/tofu/envs/homelab init
   tofu -chdir=platform/infra/tofu/envs/homelab plan -out=homelab.tfplan
   tofu -chdir=platform/infra/tofu/envs/homelab apply homelab.tfplan
   ```
5. **Kubernetes node prerequisites (Ansible, Phase 3):**
   ```bash
   cd platform/infra/ansible
   ansible-playbook playbooks/k8s-nodes.yml --check --diff --ask-become-pass
   ansible-playbook playbooks/k8s-nodes.yml --diff --ask-become-pass
   ```
6. **Cluster bootstrap (manual, not automated):** `kubeadm init` on `k8s-cp-01`, the CNI (Cilium, see [ADR-0006](docs/adr/0006-cilium-cni-plugin.md)), then `kubeadm join` on `k8s-wk-01`. The exercise steps are the practice itself.

Changes to the host or the VMs are applied only after a dry run and an explicit decision by the maintainer.

## License

MIT. See [`LICENSE`](LICENSE).
