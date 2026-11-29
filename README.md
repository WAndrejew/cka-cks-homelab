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
│   ├── setup.md            # Clone-to-lab path for a new operator
│   ├── deployment.md       # Integration Gate and step-by-step operational workflow
│   ├── inventory.md        # Historical verified hardware vs. pending post-install assumptions
│   ├── recovery.md         # Rollback, lockout recovery, VM snapshot, and reset runbooks
│   └── roadmap.md          # Phased implementation roadmap and readiness gates
├── lab.env.example         # Site file an operator copies and edits
├── lab.secrets.env.example # Password file an operator copies; never commit the copy
├── container/setup/        # Setup-runner image (toolchain only, no site data)
├── installer/autoinstall/  # Ubuntu autoinstall profile; scripts/lab.sh renders user-data.yaml
├── platform/infra/         # Infrastructure as Code
│   ├── ansible/            # Host foundation, preflight and Kubernetes node configuration management
│   │   ├── inventories/    # Environment inventory and group variables
│   │   ├── playbooks/      # Preflight, host-foundation and Kubernetes node playbooks
│   │   └── roles/          # Idempotent FQCN roles (preflight, common, headless, power, ssh/ufw, kvm, k8s node)
│   └── tofu/               # Declarative KVM/libvirt VM provisioning (dmacvicar/libvirt v0.9.x)
│       ├── envs/homelab/   # Homelab environment root module, budget guardrails, outputs
│       └── modules/libvirt_vm/ # Reusable VM + thin QCOW2 + Cloud-Init v2 module
└── scripts/                # lab.sh entrypoint, offline quality gate, preflight gate, toolchain and image fetch
```

## Key Documentation

1. [Repository Setup](docs/setup.md)
2. [Project Context & Boundaries](docs/context.md)
3. [Hardware & System Inventory](docs/inventory.md)
4. [System & Network Architecture](docs/architecture.md)
5. [Implementation Roadmap](docs/roadmap.md)
6. [Architecture Decision Records (ADRs)](docs/adr/README.md)
7. [Deployment & Integration Gate Runbook](docs/deployment.md)
8. [Recovery & Reset Runbook](docs/recovery.md)

## Install

Install the toolchain once, activate it in every new shell, copy three values, and run one script. The full clone-to-lab path, including a second run against an existing host, is [`docs/setup.md`](docs/setup.md).

```bash
sudo apt-get install -y python3.12-venv
bash scripts/install-dev-toolchain.sh
source ~/.venvs/homelab/bin/activate
export PATH="${HOME}/.local/bin:${PATH}"
cp lab.env.example lab.env
# set ADMIN_USERNAME, HYPERVISOR_HOSTNAME and HOST_IP
./scripts/lab.sh
```

`lab.sh` does not activate the virtualenv. Without the `source` line it renders the local files and then stops because `ansible-playbook` is not on `PATH`. The script asks before Ansible, before OpenTofu, and before the node-package playbook. `kubeadm init` and `join` stay manual.

The same path runs from a container that already contains the toolchain. Copy `lab.secrets.env.example` to `lab.secrets.env`, set `ADMIN_PASSWORD`, and run `./scripts/lab-container.sh`. See [`docs/setup.md`](docs/setup.md).

Details of each phase: [`docs/deployment.md`](docs/deployment.md).

## Quick Offline Validation (WSL2 / Linux)

Work from a WSL2 ext4 working copy (see [ADR-0005](docs/adr/0005-wsl2-native-working-copy-and-pinned-toolchain.md)) and install the pinned toolchain first:

```bash
bash scripts/install-dev-toolchain.sh   # prerequisite: sudo apt-get install -y python3.12-venv
source ~/.venvs/homelab/bin/activate
export PATH="${HOME}/.local/bin:${PATH}"
tofu -chdir=platform/infra/tofu/envs/homelab init -backend=false
bash scripts/validate-offline.sh --strict
```

## Getting Started

Follow [Install](#install), then [`docs/setup.md`](docs/setup.md). [`docs/deployment.md`](docs/deployment.md) is the runbook the script follows: Integration Gate, host foundation, VM provisioning, node packages, then manual `kubeadm`.

**Prerequisites**
- A Linux host with Intel VT-x enabled in the UEFI/BIOS (`/dev/kvm` present), Ubuntu 26.04, and at least 80 GiB free under `/var/lib`.
- A management workstation with Linux or WSL2 (Ubuntu), working copy on a native filesystem. `./scripts/lab.sh` creates an SSH key when `~/.ssh/id_ed25519` is missing and writes the SSH client config.
- `bash scripts/install-dev-toolchain.sh` once, then `source ~/.venvs/homelab/bin/activate` in each shell so `tofu` and `ansible-playbook` are on `PATH`.

## Security

Lab scope, accepted risks, and how to report a vulnerability: [`SECURITY.md`](SECURITY.md).

## License

MIT. See [`LICENSE`](LICENSE).
