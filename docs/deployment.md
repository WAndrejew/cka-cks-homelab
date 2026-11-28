# Infrastructure Deployment Runbook

> **Execution Gate Policy:** Do **not** execute any live Ansible playbook or OpenTofu apply until the physical Ubuntu 26.04.1 LTS reinstallation completes, every check in Section 2 passes, and explicit user approval is granted.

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

`homelab` uses a fixed LAN address (`<HOMELAB_LAN_IP>`) via a router DHCP reservation (environment-specific, not stored in Git; re-verify after the reinstall). Configure `~/.ssh/config` in WSL2 (permissions `0600`):

```sshconfig
Host homelab
    HostName <HOMELAB_LAN_IP>
    User wand
    IdentityFile ~/.ssh/id_ed25519
    IdentitiesOnly yes
    ServerAliveInterval 30

Host 10.20.0.*
    User wand
    ProxyJump homelab
    IdentityFile ~/.ssh/id_ed25519
    IdentitiesOnly yes
```

**Host key after reinstall:** the reinstall generates new SSH host keys. Read the fingerprint on the local console (`ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub`), remove the stale entry (`ssh-keygen -R <HOMELAB_LAN_IP>`), and accept the new key only if the fingerprints match.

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

   Precondition: create the gitignored host variables file from the template. The `ssh_firewall` role refuses to run without a valid `ssh_firewall_ssh_source_cidr`.

   ```bash
   cp platform/infra/ansible/inventories/homelab/host_vars/homelab.yml.example \
      platform/infra/ansible/inventories/homelab/host_vars/homelab.yml
   # set ssh_firewall_ssh_source_cidr to your LAN CIDR
   cd platform/infra/ansible
   ansible-playbook playbooks/host-foundation.yml --check --diff --ask-become-pass
   ```

   Check-mode limitations on a fresh host: packages are not installed, so tasks depending on them (libvirt group membership, `/dev/kvm` and `virsh` assertions, post-foundation memory check) are skipped. The SSH key-login test from the control node runs in check mode as well.

2. **Apply Hypervisor Foundation (Requires User Approval):**

   ```bash
   cd platform/infra/ansible
   ansible-playbook playbooks/host-foundation.yml --diff --ask-become-pass
   ```

   SSH safety sequence in `ssh_firewall`: independent key login test (`ControlPath=none`) → drop-in with backup → merged `sshd -t` → effective `sshd -T` assertion → automatic rollback on failure → reload → second key login test → UFW rules → UFW enable.

3. **Post-Apply Verification (Do Not Close Existing SSH Session First):**
   - Open a **second** WSL2 terminal and verify `ssh homelab` still connects cleanly.
   - Verify firewall state: `ssh homelab "sudo ufw status verbose"`.
   - Verify libvirt and KVM (`virsh` is not required in WSL2; `qemu+sshcmd://` is a provider-only transport and is not valid for `virsh`):

     ```bash
     ssh homelab "virsh -c qemu:///system version && virsh -c qemu:///system nodeinfo"
     ```

   - Verify host `zram` safety swap and headless boot target:

     ```bash
     ssh homelab "systemctl get-default && swapon --show && free -m"
     ```

---

## 4. Phase 2: Virtual Machine Provisioning (OpenTofu + Cloud-Init)

1. **Fetch and Verify the Pinned Cloud Image (on the WSL2 runner):**

   ```bash
   bash scripts/fetch-cloud-image.sh 20261108
   ```

   The script downloads `release-<serial>` from `cloud-images.ubuntu.com/releases/resolute/`, verifies `SHA256SUMS.gpg` with `/usr/share/keyrings/ubuntu-cloudimage-keyring.gpg`, checks the image hash, and prints the local path. The provider reads `ubuntu_cloud_image_path` **on the OpenTofu runner** and uploads it into the pool; hypervisor-local paths do not work over `qemu+sshcmd://`.

2. **Prepare Variables (`terraform.tfvars`, gitignored):**

   ```bash
   cp platform/infra/tofu/envs/homelab/terraform.tfvars.example platform/infra/tofu/envs/homelab/terraform.tfvars
   ```

   Set your SSH public key, `ubuntu_cloud_image_serial`, and `ubuntu_cloud_image_path`.

3. **Plan:**

   ```bash
   tofu -chdir=platform/infra/tofu/envs/homelab init
   tofu -chdir=platform/infra/tofu/envs/homelab plan -out=homelab.tfplan
   ```

   Verify the `resource_budget_summary` output (`2` VMs, `4` vCPUs, `5120 MiB` RAM within the `5632 MiB` guardrail).

4. **Apply Plan (Requires User Approval):**

   ```bash
   tofu -chdir=platform/infra/tofu/envs/homelab apply homelab.tfplan
   ```

   VM addresses come from the libvirt DHCP reservations (`k8s-cp-01` → `10.20.0.11`, `k8s-wk-01` → `10.20.0.21`); `wait_for_ip` waits for that lease (`source = "lease"`). A second `tofu plan` must report no changes.

5. **Verify Provisioned VMs & Cloud-Init Completion:**

   ```bash
   ssh -J homelab wand@10.20.0.11 "cloud-init status --wait && hostnamectl && free -m && swapon --show"
   ssh -J homelab wand@10.20.0.21 "cloud-init status --wait && hostnamectl && free -m && swapon --show"
   ```

   Confirm `swapon --show` returns **empty output** inside both guest VMs while `ssh homelab free -m` shows healthy host memory headroom (`>= 1.2 GiB` available).

---

## 5. Scaling to Optional Second Worker (`worker_count = 2`)

Because physical host RAM is `7.5 GiB`, setting `worker_count = 2` without adjusting per-VM memory intentionally fails OpenTofu's `max_total_vm_memory_mib` precondition (covered by `tofu test`).

When practicing two-worker scheduling, `cordon`/`drain`, or topology-spread drills, adjust `platform/infra/tofu/envs/homelab/terraform.tfvars` explicitly:

```hcl
worker_count             = 2
control_plane_memory_mib = 2048
worker_memory_mib        = 1792
```

Run `tofu plan` and `tofu apply` (restarts existing VMs with resized memory and provisions `k8s-wk-02` at `10.20.0.22`).

---

## 6. Changing Cloud-Init Inputs or the Base Image

- **Cloud-init inputs** (SSH keys, user data): the `instance-id` is derived from the rendered content. A change replaces the cidata ISO, and cloud-init re-runs per-instance modules on the next VM boot (including new SSH host keys). Prefer rebuilding the VM (see `docs/recovery.md`, Section 4).
- **Base image serial:** the serial is part of the base volume name, so changing it creates a new base volume and changes the backing path of every VM overlay. Expect the overlays (and therefore all guest disk state) to be replaced; review the plan carefully before applying.
