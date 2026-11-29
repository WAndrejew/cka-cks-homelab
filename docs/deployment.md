# Infrastructure Deployment Runbook

> **Execution Gate Policy:** Do **not** execute any live Ansible playbook or OpenTofu apply until the physical Ubuntu 26.04.1 LTS reinstallation completes, every check in Section 2 passes, and explicit user approval is granted.

## Start here

New operators follow [`setup.md`](setup.md) first (toolchain, `PATH`, and `lab.env`). `./scripts/lab-container.sh` is the same path inside the setup image. The host entrypoint is:

```bash
source ~/.venvs/homelab/bin/activate
export PATH="${HOME}/.local/bin:${PATH}"
cp lab.env.example lab.env
# ADMIN_USERNAME, HYPERVISOR_HOSTNAME, HOST_IP
./scripts/lab.sh
```

`./scripts/lab.sh` renders `platform/config/lab.generated.json` (read by Ansible and OpenTofu), `installer/autoinstall/user-data.yaml`, and `~/.ssh/config.d/lab.conf` plus `k8scp.conf` and `k8swk.conf`. The SSH alias defaults to `HYPERVISOR_HOSTNAME`. `LAN_CIDR` defaults to the `/24` of `HOST_IP`. Guest addresses default to `10.20.0.0/24` (control plane host 11, workers from host 21); pod and service CIDRs default to `10.244.0.0/16` and `10.96.0.0/12`. Set the optional keys in `lab.env` to change them, then re-run the script.

When the hypervisor is down, the script prints the USB step and exits. Boot the autoinstall media, reserve `HOST_IP` on the router, accept the SSH host key after comparing it with the console, and run `./scripts/lab.sh` again. It asks before Ansible, before OpenTofu, and before the node-package playbook. `kubeadm init` and `join` are printed and not run.

`./scripts/lab.sh render` rewrites the generated files and does not connect to the host.

---

## 1. Management Workstation Prerequisites (WSL2 Ubuntu)

All Infrastructure as Code operations run from **WSL2 (`Ubuntu`)** on the Windows management workstation over OpenSSH.

### 1.1 Working Copy Location

Operate from a working copy on the WSL2 ext4 filesystem (e.g. `~/src/homelab`), opened in Cursor via the WSL remote integration. Do **not** run Ansible or OpenTofu from `/mnt/c/...`:

- drvfs mounts without the `metadata` option report every file as `0777`; Ansible then ignores `platform/infra/ansible/ansible.cfg` (world-writable directory) and silently loses inventory, `roles_path`, and `collections_path`.
- OpenSSH rejects private keys with open permissions, and local OpenTofu state on `/mnt/c` is readable by every Windows process.

`scripts/validate-offline.sh` exports `ANSIBLE_CONFIG` explicitly, so the offline quality gate also works from `/mnt/c`; live operations must not rely on that.

### 1.2 Pinned Toolchain

| Tool | Version | Location |
| --- | --- | --- |
| OpenTofu | `1.13.10` | `~/.local/bin/tofu` |
| ShellCheck | `0.11.0` | `~/.local/bin/shellcheck` |
| ansible-core | `2.21.6` (newest series supporting Python 3.12) | `~/.venvs/homelab` |
| ansible-lint | `26.11.1` | `~/.venvs/homelab` |
| yamllint | `1.38.0` | `~/.venvs/homelab` |
| ansible.posix / community.general | `2.2.2` / `14.0.1` | `platform/infra/ansible/collections/` (gitignored) |

Downloads are verified against SHA256 digests pinned in `scripts/install-dev-toolchain.sh`; Python packages are installed from the hash-locked `requirements-dev.txt` (`pip --require-hashes`).

```bash
# One-time privileged prerequisite (review before running)
sudo apt-get install -y python3.12-venv

# User-space installation (idempotent)
bash scripts/install-dev-toolchain.sh
source ~/.venvs/homelab/bin/activate
export PATH="${HOME}/.local/bin:${PATH}"
```

### 1.3 SSH Client Alias (`~/.ssh/config` in WSL2)

The hypervisor address is `HOST_IP` from `lab.env`, reserved on the router. `./scripts/lab.sh` writes `~/.ssh/config.d/lab.conf`, `k8scp.conf`, and `k8swk.conf` (mode `0600`) and adds `Include config.d/*.conf` to `~/.ssh/config` when that line is missing. A second active worker is `k8swk-02.conf`. The guest `Host` pattern follows `VM_NETWORK_CIDR` (the default pattern is `10.20.0.*`):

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

`k8scp.conf` and `k8swk.conf` use the same user, identity file, and `ProxyJump`. `Host k8scp` also matches the control-plane VM name, and `Host k8swk` also matches the worker VM name. Addresses follow `CONTROL_PLANE_HOSTNUM` and `WORKER_HOSTNUM_BASE`.

**Host key after reinstall:** the reinstall generates new SSH host keys. Read the fingerprint on the local console (`ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub`), remove the stale entry (`ssh-keygen -R <HOST_IP>`), and accept the new key only if the fingerprints match.

### 1.4 Strict Offline Repository Validation

```bash
tofu -chdir=platform/infra/tofu/envs/homelab init -backend=false
bash scripts/validate-offline.sh --strict
```

The suite runs LF checks, per-file `bash -n`, ShellCheck, Python syntax, `yamllint --strict`, the collection pin check, `ansible-playbook --syntax-check`, `ansible-lint` (production profile), `tofu fmt`, `tofu validate`, `tofu test` (mocked provider), and a secret/state hygiene check over committable files. `--strict` fails on any skipped check.

`platform/infra/tofu/envs/homelab/.terraform.lock.hcl` is generated for `linux_amd64` and tracked in Git. The OpenTofu registry publishes no GPG keys for `dmacvicar/libvirt`, so provider signature verification is skipped; integrity relies on the lock file hashes (trust on first use).

---

## 2. Mandatory Post-Installation Integration Gate

Once Ubuntu 26.04.1 LTS is freshly installed across the entire 256 GB (`238.5 GiB` usable) NVMe SSD and Intel VT-x (`vmx`) is enabled in the Lenovo Yoga 720 UEFI BIOS:

1. Run the read-only Integration Gate script from WSL2 (no `sudo`, no state changes; remote output is parsed as untrusted data):

   ```bash
   bash scripts/preflight-gate.sh
   ```

   It checks OS, cgroup v2, `vmx`, `/dev/kvm`, memory, storage, default route, DNS and HTTPS egress, `sudo` group membership, NTP sync, and IPv4 overlaps of the VM, pod, and service CIDRs (`platform/infra/ansible/roles/host_preflight/files/check_cidr_overlap.py`) on both WSL2 and the host. Windows-side VPN routes are invisible from WSL2 in NAT mode and must be checked manually.

2. Run the read-only Ansible preflight playbook:

   ```bash
   cd platform/infra/ansible
   ansible-playbook playbooks/preflight.yml
   ```

3. Update [`docs/inventory.md`](inventory.md) with verified post-install facts and ADRs `0001`–`0004` accepted (2026-11-28).
4. **Stop and obtain explicit user approval** before proceeding to Section 3.

---

## 3. Phase 1: Physical Hypervisor Configuration (Ansible)

1. **Dry-Run (`--check --diff`) First:**

   `./scripts/lab.sh` runs this playbook after confirmation. The manual form, from a shell that already has `platform/config/lab.generated.json`:

   ```bash
   export ANSIBLE_CONFIG=platform/infra/ansible/ansible.cfg
   ansible-playbook platform/infra/ansible/playbooks/host-foundation.yml --check --diff --ask-become-pass
   ```

   Check-mode limitations on a fresh host: packages are not installed, so tasks depending on them (libvirt group membership, `/dev/kvm` and `virsh` assertions, post-foundation memory check) are skipped. The SSH key-login test from the control node runs in check mode as well.

2. **Apply Hypervisor Foundation (Requires User Approval):**

   ```bash
   cd platform/infra/ansible
   ansible-playbook playbooks/host-foundation.yml --diff --ask-become-pass
   ```

   SSH safety sequence in `ssh_firewall`: independent key login test (`ControlPath=none`) → drop-in with backup → merged `sshd -t` → effective `sshd -T` assertion → automatic rollback on failure → reload → second key login test → UFW rules → UFW enable.

3. **Post-Apply Verification (Do Not Close Existing SSH Session First):**
   - Open a **second** WSL2 terminal and verify `ssh <ssh_alias>` still connects cleanly.
   - Verify firewall state: `ssh <ssh_alias> "sudo ufw status verbose"`.
   - Verify libvirt and KVM (`virsh` is not required in WSL2; `qemu+sshcmd://` is a provider-only transport and is not valid for `virsh`):

     ```bash
     ssh <ssh_alias> "virsh -c qemu:///system version && virsh -c qemu:///system nodeinfo"
     ```

   - Verify host `zram` safety swap and headless boot target:

     ```bash
     ssh <ssh_alias> "systemctl get-default && swapon --show && free -m"
     ```

---

## 4. Phase 2: Virtual Machine Provisioning (OpenTofu + Cloud-Init)

1. **Fetch and Verify the Pinned Cloud Image (on the WSL2 runner):**

   ```bash
   bash scripts/fetch-cloud-image.sh 20261108
   ```

   `./scripts/lab.sh` passes the codename, version, and architecture from `lab.env` (defaults `resolute`, `26.04`, `amd64`). The script downloads `release-<serial>` from `cloud-images.ubuntu.com/releases/<codename>/`, verifies `SHA256SUMS.gpg` with `/usr/share/keyrings/ubuntu-cloudimage-keyring.gpg`, checks the image hash, and prints the local path. The provider reads `ubuntu_cloud_image_path` **on the OpenTofu runner** and uploads it into the pool; hypervisor-local paths do not work over `qemu+sshcmd://`.

2. **Plan** (`./scripts/lab.sh` runs init, plan and apply after confirmation; OpenTofu reads `platform/config/lab.generated.json`):

   ```bash
   tofu -chdir=platform/infra/tofu/envs/homelab init
   tofu -chdir=platform/infra/tofu/envs/homelab plan -out=homelab.tfplan
   ```

   Verify the `resource_budget_summary` output (`2` VMs, `4` vCPUs, `5120 MiB` RAM within the `5632 MiB` guardrail).

3. **Apply Plan (Requires User Approval):**

   ```bash
   tofu -chdir=platform/infra/tofu/envs/homelab apply homelab.tfplan
   ```

   VM addresses come from the libvirt DHCP reservations (`k8s-cp-01` → `10.20.0.11`, `k8s-wk-01` → `10.20.0.21`); `wait_for_ip` waits for that lease (`source = "lease"`). A second `tofu plan` must report no changes.

4. **Verify Provisioned VMs & Cloud-Init Completion:**

   ```bash
   ssh -J <ssh_alias> <ADMIN_USERNAME>@<control-plane-ip> "cloud-init status --wait && hostnamectl && free -m && swapon --show"
   ssh -J <ssh_alias> <ADMIN_USERNAME>@<worker-ip> "cloud-init status --wait && hostnamectl && free -m && swapon --show"
   ```

   Confirm `swapon --show` returns **empty output** inside both guest VMs while `ssh <ssh_alias> free -m` shows healthy host memory headroom (`>= 1.2 GiB` available).

---

## 5. Scaling to Optional Second Worker (`worker_count = 2`)

Because physical host RAM is `7.5 GiB`, setting `worker_count = 2` without adjusting per-VM memory intentionally fails OpenTofu's `max_total_vm_memory_mib` precondition (covered by `tofu test`).

When practicing two-worker scheduling, `cordon`/`drain`, or topology-spread drills, set these keys in `lab.env` and re-run `./scripts/lab.sh render`, then plan and apply:

```bash
WORKER_COUNT=2
CONTROL_PLANE_MEMORY_MIB=2048
WORKER_MEMORY_MIB=1792
```

That restarts existing VMs with resized memory and provisions `k8s-wk-02` at host number `WORKER_HOSTNUM_BASE + 1` (default `10.20.0.22`).

---

## 6. Changing Cloud-Init Inputs or the Base Image

- **Cloud-init inputs** (SSH keys, user data): the `instance-id` is derived from the rendered content. A change replaces the cidata ISO, and cloud-init re-runs per-instance modules on the next VM boot (including new SSH host keys). Prefer rebuilding the VM (see `docs/recovery.md`, Section 4).
- **Base image serial, release, or architecture:** those values are part of the base volume name (`ubuntu-<version>-<arch>-<serial>.qcow2`), so changing them creates a new base volume and changes the backing path of every VM overlay. Expect the overlays (and therefore all guest disk state) to be replaced; review the plan carefully before applying.
