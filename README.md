# Kubernetes Homelab (CKA & CKS Preparation)

Reproducible local Kubernetes homelab engineered with **KVM/libvirt**, **OpenTofu**, **Cloud-Init**, **Ansible**, and **`kubeadm`** on a single Ubuntu 26.04.1 LTS host, designed specifically for **Certified Kubernetes Administrator (CKA)** and **Certified Kubernetes Security Specialist (CKS)** practice.

> **Current Status (2026-11-30): Phases 1–3 applied, LFS258 chapter 3 done by hand**
>
> The physical hypervisor (`homelab`, Lenovo Yoga 720-13IKB, Ubuntu 26.04.1 LTS) hosts two KVM guests, `k8s-cp-01` and `k8s-wk-01`. Both have containerd, `kubelet`, `kubeadm` and `kubectl` `1.37.3` installed and held. Guest SSH is key-only, and forwarding from the guest network into the home LAN is dropped. LFS258 chapter 3 is complete: `kubeadm init`, Cilium, and `kubeadm join` were run manually. Nodes `cp` and `worker` are `Ready` at `v1.37.3`. `cri-tools` is pinned in the node role and is not held on both guests yet. Verified facts are in [`docs/inventory.md`](docs/inventory.md); the phase checklist is [`docs/roadmap.md`](docs/roadmap.md).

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

```mermaid
%%{init: {"flowchart": {"nodeSpacing": 12, "rankSpacing": 22, "padding": 4}}}%%
flowchart TB
  workstation["Management workstation · Windows + WSL2<br/>Git, OpenTofu, Ansible, linter suite · OpenSSH ProxyJump"]
  workstation -->|"SSH / qemu+sshcmd://"| host

  subgraph host ["Physical host: homelab · Ubuntu 26.04.1"]
    direction TB
    hostBase["Headless multi-user.target, zram, UFW, hardened OpenSSH, KVM/QEMU/libvirtd"]
    subgraph nat ["Libvirt NAT virbr-k8s · 10.20.0.0/24"]
      direction LR
      cp["k8s-cp-01<br/>10.20.0.11 · 2.5 GiB"]
      wk["k8s-wk-01<br/>10.20.0.21 · 2.5 GiB"]
      wkOpt["k8s-wk-02 optional<br/>rebudget RAM"]
    end
  end

  classDef optional stroke-dasharray: 5 5
  class wkOpt optional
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
│   ├── inventory.md        # Verified hardware, hypervisor, and guest facts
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

## Workstation SSH

`./scripts/lab.sh` writes the OpenSSH client config on the workstation. The setup container runs the same script and uses the mounted `~/.ssh`. Nothing in this step changes `sshd` on the workstation.

On each run the script does three things:

1. Create `~/.ssh/id_ed25519` when that public key is missing. `SSH_IDENTITY_FILE` in `lab.env` overrides the path. Set it before the first render.
2. Write `~/.ssh/config.d/lab.conf`, `k8scp.conf`, and `k8swk.conf` with mode `0600`. A second active worker is `k8swk-02.conf`. A worker file whose VM is no longer active is removed on the next render.
3. Add `Include config.d/*.conf` to `~/.ssh/config` when that line is absent.

`HYPERVISOR_HOSTNAME` is the SSH alias. The guest `Host` pattern is the first three octets of `VM_NETWORK_CIDR` (default `10.20.0.*`):

```sshconfig
Host <ssh_alias>
    HostName <HOST_IP>
    User <ADMIN_USERNAME>
    IdentityFile ~/.ssh/id_ed25519
    IdentitiesOnly yes
    ServerAliveInterval 30

Host 10.20.0.*
    User <ADMIN_USERNAME>
    ProxyJump <ssh_alias>
    IdentityFile ~/.ssh/id_ed25519
    IdentitiesOnly yes
```

The same render writes one file per guest. Addresses come from `CONTROL_PLANE_HOSTNUM` and `WORKER_HOSTNUM_BASE` (defaults `10.20.0.11` and `10.20.0.21`). The short names stay `k8scp` and `k8swk`; the VM name is a second alias (`k8s-cp-01`, `k8s-wk-01` with the default prefix):

```sshconfig
Host k8scp <control-plane-name>
    HostName 10.20.0.11
    User <ADMIN_USERNAME>
    ProxyJump <ssh_alias>
    IdentityFile ~/.ssh/id_ed25519
    IdentitiesOnly yes

Host k8swk <worker-name>
    HostName 10.20.0.21
    User <ADMIN_USERNAME>
    ProxyJump <ssh_alias>
    IdentityFile ~/.ssh/id_ed25519
    IdentitiesOnly yes
```

After that include is present, `ssh <ssh_alias>` reaches the hypervisor, `ssh k8scp` reaches the control plane, and `ssh k8swk` reaches the worker. `ssh <ADMIN_USERNAME>@10.20.0.11` is the same path through the `Host 10.20.0.*` block. OpenTofu uses `qemu+sshcmd://` and this client config. The render overwrites these files.

After a reinstall, compare the console fingerprint (`ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub`) with the key SSH offers before accepting it. Remove a stale entry with `ssh-keygen -R <HOST_IP>`. The full check is in [`docs/deployment.md`](docs/deployment.md), section 1.3.

## kubectl from WSL

The guest network `10.20.0.0/24` is not routed to the workstation. `kubectl` does not use OpenSSH `Host` aliases. After `kubeadm init` with `controlPlaneEndpoint: k8scp:6443`, the kubeconfig server is `https://k8scp:6443` and the API certificate is issued for that name. WSL has no resolver entry for `k8scp`, so `kubectl` from the workstation fails before it sends any object.

`./scripts/lab.sh` does not write this client config. Add `~/.ssh/config.d/k8s-api.conf` (mode `0600`):

```sshconfig
Host k8s-api
    HostName <HOST_IP>
    User <ADMIN_USERNAME>
    IdentityFile ~/.ssh/id_ed25519
    IdentitiesOnly yes
    LocalForward 127.0.0.1:6443 10.20.0.11:6443
    ExitOnForwardFailure yes
```

The forward listens on the workstation and connects to the control plane from the hypervisor. Point the API name at that listener. On WSL this is `/etc/hosts`:

```text
127.0.0.1 k8scp
```

An `ssh` alias with its own `HostName` does not use this line. `Host 10.20.0.*` from `lab.conf` still reaches the guest through `ProxyJump`.

Start the tunnel in a second terminal and leave it running. The admin kubeconfig is copied from `/etc/kubernetes/admin.conf` on the control plane and stays outside Git.

```bash
ssh -N k8s-api
export KUBECONFIG=<path-to-admin.conf>
kubectl get nodes
```

Commands that should run on the node do not need the tunnel: `ssh <ADMIN_USERNAME>@10.20.0.11 kubectl get nodes`.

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
- A management workstation with Linux or WSL2 (Ubuntu) and the working copy on a native filesystem. [Workstation SSH](#workstation-ssh) is written by `./scripts/lab.sh`.
- `bash scripts/install-dev-toolchain.sh` once, then `source ~/.venvs/homelab/bin/activate` in each shell so `tofu` and `ansible-playbook` are on `PATH`.

## Security

Lab scope, accepted risks, and how to report a vulnerability: [`SECURITY.md`](SECURITY.md).

## License

MIT. See [`LICENSE`](LICENSE).
