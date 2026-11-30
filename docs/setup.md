# Repository Setup

This is the path a new operator follows after cloning the repository. Site-specific values stay in gitignored files. The committed tree contains no hostname, LAN address, SSH private key, password, or OpenTofu state.

The reference deployment is one small Ubuntu 26.04 host (7.5 GiB RAM, Wi-Fi only) used for CKA/CKS practice. Another site reuses the same entrypoint. It does not reuse the laptop model recorded in [`inventory.md`](inventory.md).

Phase-by-phase commands and checks: [`deployment.md`](deployment.md).

## What a clone contains

| In Git | Created on the workstation, not committed |
| :--- | :--- |
| Playbooks, roles, OpenTofu modules, `lab.env.example` | `lab.env` |
| `installer/autoinstall/user-data.yaml.example` (placeholders only) | `installer/autoinstall/user-data.yaml` (password hash and public key, mode `0600`) |
| | `platform/config/lab.generated.json` |
| | `~/.ssh/config.d/lab.conf`, `k8scp.conf`, `k8swk.conf` |
| | OpenTofu state and `homelab.tfplan` under `platform/infra/tofu/envs/homelab/` |
| | Ansible collections under `platform/infra/ansible/collections/` |
| | Cloud image cache under `~/.cache/homelab/images/` |

`./scripts/lab.sh` is the only entrypoint that writes those local files. `./scripts/lab.sh render` rewrites them and does not connect to the host.

## 1. Workstation

Use Linux or WSL2 Ubuntu. Keep the working copy on a native Linux filesystem. Ansible ignores `ansible.cfg` on a WSL `/mnt/c` mount because that mount reports every file as world-writable.

Install the one privileged package, then the pinned user-space toolchain:

```bash
sudo apt-get install -y python3.12-venv
bash scripts/install-dev-toolchain.sh
```

The script installs OpenTofu `1.13.10` and ShellCheck `0.11.0` into `~/.local/bin`, and `ansible-core` `2.21.6` into `~/.venvs/homelab`. It does not change the current shell.

Every new shell that runs `./scripts/lab.sh` needs both tools on `PATH`. `lab.sh` does not activate the virtualenv. Without it, rendering can succeed and the script then stops with `ansible-playbook is missing`.

```bash
source ~/.venvs/homelab/bin/activate
export PATH="${HOME}/.local/bin:${PATH}"
```

Confirm both binaries resolve before continuing:

```bash
command -v tofu
command -v ansible-playbook
```

## 2. Site file

`lab.env` is the only file an operator edits.

```bash
cp lab.env.example lab.env
```

Required:

| Key | Rule |
| :--- | :--- |
| `ADMIN_USERNAME` | Linux account name, `^[a-z_][a-z0-9_-]{0,31}$`. This user must already exist on an installed host and be in the `sudo` group. The repository does not create it except through the autoinstall profile. |
| `HYPERVISOR_HOSTNAME` | Single DNS label. Must equal the hostname the host already reports. The repository does not rename hosts. Also the default SSH alias, so it must be free in `~/.ssh/config`. |
| `HOST_IP` | IPv4 address reserved for that host on the router. |

Optional keys are commented in `lab.env.example`. Leave them unset to keep the defaults:

- LAN CIDR: the `/24` that contains `HOST_IP`
- VM network: `10.20.0.0/24` (must be a `/24`)
- Control plane: host `11` (`10.20.0.11`), workers from host `21`
- Pod CIDR `10.244.0.0/16`, service CIDR `10.96.0.0/12`
- One worker, 2 vCPU, 2560 MiB, disks 30 GiB (control plane) and 40 GiB (worker)
- Timezone `Europe/Berlin`, Ubuntu cloud image `resolute` / `26.04` / `amd64`, serial `20261108`
- Guest names `k8s-cp-01` and `k8s-wk-01`, bridge `virbr-k8s`, MAC prefix `52:54:00:20:00`
- DNS domain `<hostname>.internal`, pool `/var/lib/libvirt/pools/<hostname>`
- Installer locale `en_US.UTF-8`, keyboard `us` / `altgr-intl`
- Kubernetes `1.37.3-1.1`, cri-tools `1.37.0-1.1`, containerd `2.2.2-0ubuntu1.2`
- Host check Ubuntu `26.04` `x86_64`, RAM ceiling `5632` MiB, zram `2048` MiB, modules `kvm,kvm_intel`

The VM network, the LAN, the pod CIDR, and the service CIDR must not overlap. Guest addresses are DHCP reservations; do not add a second static addressing path.

Set overrides before the first apply. Changing the image release, the serial, the MAC prefix, the bridge, or the cloud-init inputs later replaces VM disks or network identity. See [`deployment.md`](deployment.md), sections 5 and 6.

A second worker (`WORKER_COUNT=2`) at the default 2560 MiB exceeds the memory guardrail. On the reference host set `CONTROL_PLANE_MEMORY_MIB=2048` and `WORKER_MEMORY_MIB=1792` in the same file. The guardrail is `max_total_vm_memory_mib` (default 5632) in `platform/infra/tofu/envs/homelab/variables.tf`.

## 3. First run

```bash
source ~/.venvs/homelab/bin/activate
export PATH="${HOME}/.local/bin:${PATH}"
./scripts/lab.sh
```

The script does the following, in order.

1. Create `~/.ssh/id_ed25519` when that public key is missing (`SSH_IDENTITY_FILE` overrides the path).
2. Render `platform/config/lab.generated.json` and `~/.ssh/config.d/lab.conf`, plus `k8scp.conf` and `k8swk.conf` for the guests. Add `Include config.d/*.conf` to `~/.ssh/config` when that line is absent. A second active worker is `k8swk-02.conf`.
3. Ask for the administrator password when `installer/autoinstall/user-data.yaml` is missing or its username or hostname differ. It stores a SHA-512 hash only. The same password is the sudo password on the hypervisor. Guest VMs get passwordless sudo for this user ([ADR-0007](adr/0007-passwordless-sudo-on-lab-guests.md)).
4. Stop when the SSH alias is not reachable. The message names the rendered `user-data.yaml` to place on Ubuntu autoinstall media. The installer sets the hostname, the user, key-only SSH, and the largest-disk layout. Keyboard layout in that profile is `us` / `altgr-intl`. Reserve `HOST_IP` on the router, compare the console host key with the key SSH offers, then run `./scripts/lab.sh` again.
5. Run the read-only Integration Gate (`scripts/preflight-gate.sh`). The host must be Ubuntu 26.04 x86_64 with cgroup v2, VT-x, `/dev/kvm`, at least 7000 MiB total RAM, at least 5200 MiB available, at least 80 GiB free on `/var/lib`, a default route, DNS, and HTTPS egress. The SSH user must be in the `sudo` group.
6. Ask before Ansible, then apply `platform/infra/ansible/playbooks/host-foundation.yml`. Ansible asks for the hypervisor sudo password.
7. Ask before OpenTofu, then fetch the pinned cloud image, run `tofu init`, `tofu plan`, and `tofu apply` on that plan. There is no second prompt after the plan is printed. Read the plan in the output before leaving the terminal unattended.
8. Ask before node packages, then apply `platform/infra/ansible/playbooks/k8s-nodes.yml`.
9. Print the SSH command for `kubeadm init`. The script does not run `kubeadm init`, the CNI install, or `kubeadm join`.

On a host that already matches this repository, the gate and the Ansible memory check both require 5200 MiB available. Two guests at 2560 MiB leave less than that on a 7.5 GiB machine, and the run stops before Ansible. Shut the guests off first. OpenTofu's desired power state is running, so the following apply starts them again. With a local state file that matches the host, that plan is the only change. A missing state file plans new disks and domains for guests that already exist; do not apply that plan.

A later run against an unchanged lab does not reinstall Ubuntu. SSH success skips the USB step. Ansible should report no changes. `kubelet` stays enabled and inactive until `kubeadm init` or `join`.

## Setup container

`scripts/lab-container.sh` builds `homelab-setup:local` and runs the same `lab.sh` path inside that image ([ADR-0008](adr/0008-setup-container.md)). The image contains the pinned toolchain. It does not contain `lab.env`, SSH keys, or passwords.

```bash
cp lab.secrets.env.example lab.secrets.env
# set ADMIN_PASSWORD (hypervisor sudo and installer password)
chmod 600 lab.secrets.env
./scripts/lab-container.sh
```

`lab.env` is read from the mounted working copy. Secret files are mounted read-only and parsed as `KEY=value`:

- `lab.secrets.env`
- `secrets/*.env` (later files override earlier ones)
- extra files: `./scripts/lab-container.sh --secret-file /path/to/more.env`

`ADMIN_PASSWORD` is the only secret the setup reads today. The container sets `HOMELAB_ASSUME_YES=1`, so the three confirmations are answered yes and the OpenTofu plan is applied as soon as it is written. `./scripts/lab-container.sh render` rewrites local files and does not connect to the host. An apply with no secret file stops before SSH.

The container runs as the calling user, with the repository, `~/.ssh`, and `~/.cache` mounted at the same paths, and uses the host network so the hypervisor route is the workstation route. OpenTofu state stays in the working copy. Do not apply from a checkout that does not have that state.

## 4. What stays manual

Cluster bootstrap, upgrades, etcd backup and restore, and the CKA/CKS drills stay outside this setup. The node playbook installs and holds `kubelet`, `kubeadm`, and `kubectl` `1.37.3-1.1`, `cri-tools` `1.37.0-1.1` (`crictl`), and `containerd` from the Ubuntu archive. It does not create a cluster. The `v1.37` package index has no `cri-tools` build at `1.37.3-1.1`.

## 5. Publishing a fork

Commit the toolchain pins, the example files, and the IaC. Do not commit `lab.env`, `lab.secrets.env`, `secrets/*.env`, `lab.generated.json`, `user-data.yaml`, `*.tfstate`, `*.tfplan`, or `*.tfvars`. The Integration Gate and both playbooks are safe to re-run only when the local OpenTofu state is the state that created the guests.
