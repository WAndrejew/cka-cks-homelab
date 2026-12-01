# Homelab Implementation Roadmap

This roadmap tracks the progression from offline repository engineering through post-reinstall host verification to full CKA/CKS practice readiness.

---

## Phase 0: Offline Repository Engineering

**Status:** Complete (2026-11-28, WSL2 working copy)

- [x] Preserve pre-reinstall discovery as historical baseline (kept in local, unpublished notes).
- [x] Establish repository documentation (`README.md`, `context.md`, `inventory.md`, `architecture.md`, `roadmap.md`, `deployment.md`, `recovery.md`) and ADRs (initially `Proposed`, accepted 2026-11-28).
- [x] Configure `.editorconfig`, `.gitignore`, and scoped Cursor Rules (`20-ansible.mdc`, `30-opentofu.mdc`, `40-kubernetes.mdc`).
- [x] Implement Ansible host foundation (`host_preflight`, `common`, `headless`, `power_management`, `ssh_firewall`, `kvm_libvirt`) — statically validated only; behavior on the real host is unverified.
- [x] Implement OpenTofu VM foundation (`dmacvicar/libvirt` `= 0.9.9`, NAT network with DHCP reservations, storage pool, reusable `libvirt_vm` module, `yamlencode` cloud-init, RAM budget guardrails, `tofu test` with mocked provider) — not yet planned against a live libvirt.
- [x] Prepare `.yamllint.yml`, `.ansible-lint`, `scripts/validate-offline.sh`, `scripts/preflight-gate.sh`, `scripts/fetch-cloud-image.sh`, and `scripts/install-dev-toolchain.sh`.
- [x] Independent code review and remediation of WP1–WP4 findings (SSH lockout safety, bootstrap ordering, addressing single source of truth, image/provider pinning, quality gate defects).
- [x] Pinned WSL2 toolchain: OpenTofu `1.13.10` and ShellCheck `0.11.0` installed; provider lock file generated.
- [x] Python toolchain (`ansible-core 2.21.6`, `ansible-lint 26.11.1`, `yamllint 1.38.0`) and repo-local collections installed; `bash scripts/validate-offline.sh --strict` passes with zero skipped checks (2026-11-28, WSL2 copy: 12 passed, 0 skipped, 0 failed).
- [x] Move day-to-day work to the WSL2 ext4 working copy (`~/src/homelab`) and open it in Cursor via WSL.
- [x] Prepare public repository: MIT license, sensitive values removed from tracked files and Git history, local secrets moved to gitignored files (2026-11-28: `gitleaks` reports no leaks on the full history and on the HEAD snapshot; history recreated with 4 commits).
- [x] Publish `main` to `github.com/WAndrejew/cka-cks-homelab` over SSH (2026-11-28).
- [x] GitHub Secret Scanning: no findings in the repository Security tab (2026-11-28, reported by the user). Enablement of Push Protection is not confirmed by the agent.
- [x] Mark cloud-init outputs of `libvirt_vm` as `sensitive = true` (2026-11-28; `tofu validate`, `tofu test` and `tofu plan` pass, plan reports no changes).
- [x] Accept [ADR-0007](adr/0007-passwordless-sudo-on-lab-guests.md): passwordless sudo for the administrative user on lab guests only (2026-11-28, user decision).

---

## Mandatory Integration Gate (Blocker Before Phase 1)

**Status:** Passed (2026-11-28); Phase 1 applied with explicit user approval

No Ansible playbook or OpenTofu configuration may be applied until all gate criteria pass:

- [x] Ubuntu 26.04.1 LTS installation completed dedicating the full 256 GB NVMe SSD (`238.5 GiB` usable) (2026-11-28: `lsblk` shows `nvme0n1` 238.5G with `nvme0n1p1` 1G vfat `/boot/efi` and `nvme0n1p2` 237.4G ext4 `/`; no other partitions).
- [x] Intel VT-x enabled in UEFI BIOS and `/dev/kvm` verified on `homelab` (2026-11-28: `vmx` in `/proc/cpuinfo`, `lscpu` reports VT-x, `/dev/kvm` present, group `kvm`).
- [x] Free storage on `/var/lib` verified (gate minimum `80 GiB`; `>= 120 GiB` recommended for snapshots) (2026-11-28: `df -h /var/lib` on `/dev/nvme0n1p2` shows 210G available of 233G).
- [x] Physical memory verified (`MemTotal >= 7000 MiB`; `MemAvailable >= 5200 MiB` in headless mode) (2026-11-28: `free -m` shows 7658 MiB total, 6514 MiB available. Measured with `graphical.target` active, which uses more RAM than headless, so the headless value is expected to be equal or higher).
- [x] New SSH host key fingerprint verified on the local console (`ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub`, fingerprint not published; matches the key accepted on first connect 2026-11-28; confirmed by user at the physical console).
- [x] Non-interactive SSH key connectivity (`ssh -o BatchMode=yes homelab true`) verified from WSL2 (2026-11-28, key fingerprint not published).
- [x] WSL2 management toolchain installed (`tofu`, `ansible-core`, `ansible-lint`, `yamllint`, `shellcheck`) and `bash scripts/validate-offline.sh --strict` passes with zero skipped checks (2026-11-28: 12 passed, 0 skipped, 0 failed).
- [x] VM, pod, and service CIDRs (`10.20.0.0/24`, `10.244.0.0/16`, `10.96.0.0/12`) have no IPv4 overlap on WSL2 and `homelab`; router DHCP reservation for `homelab` (`<HOMELAB_LAN_IP>`, user-provided) re-verified (2026-11-28: `check_cidr_overlap.py --exclude-dev virbr-k8s` reports OK on WSL2 and `homelab`; SSH to `<HOMELAB_LAN_IP>` succeeds).
- [x] Read-only gate script (`bash scripts/preflight-gate.sh`) and `ansible-playbook playbooks/preflight.yml` executed and reviewed (2026-11-28: script passes with 0 failures and 0 warnings; `ansible-playbook playbooks/preflight.yml --check --diff` ok=15, changed=0, failed=0 against `homelab`).
- [x] ADRs (`0001`–`0004`) reviewed and transitioned from `Proposed` to `Accepted` (2026-11-28, user decision).
- [x] Explicit user approval granted for Phase 1 execution (2026-11-28, given in chat before the apply run).

---

## Phase 1: Physical Hypervisor Foundation (Ansible)

**Status:** Applied (2026-11-28); post-apply verification complete

- [x] Run `ansible-playbook playbooks/host-foundation.yml --check --diff` and review planned changes (2026-11-28, final check run `failed=0`).
- [x] Apply `host-foundation.yml` to configure base packages, host `zram` safety swap, `multi-user.target`, lid/suspend inhibition, hardened SSH + UFW, and KVM/libvirt daemon + pool directory (2026-11-28: `ok=71 changed=28 failed=0`).
- [x] Verify the `libvirtd` socket-activation change on `homelab` (2026-11-28, `host-foundation.yml --tags kvm`: `ok=32 changed=0 failed=0 skipped=2`; `libvirtd.socket` managed and active, `libvirtd.service` enabled and not forced to start).
- [x] Remove the unmanaged libvirt `default` NAT network `192.168.122.0/24` via `kvm_libvirt` (ADR-0003 defines only `virbr-k8s`). Verified: `virsh net-list --all` empty, bridge `virbr0` gone (2026-11-28, `changed=2` in the follow-up run, `failed=0`).
- [x] Verify `virsh` access for the administrative user after the apply (`ssh <ssh_alias> "virsh -c qemu:///system net-list --all"` succeeds; group `libvirt` active in new sessions). `virsh ... version` is not yet run separately.
- [x] Verify SSH key login after hardening with a fresh session and the effective `sshd -T` values (2026-11-28: `passwordauthentication no`, `permitrootlogin no`, `kbdinteractiveauthentication no`, `pubkeyauthentication yes`; key login via `BatchMode` works).
- [x] Verify UFW active ruleset (2026-11-28, `sudo ufw status verbose`): `22/tcp ALLOW IN <LAN_CIDR>` only, legacy `22/tcp (OpenSSH)` any-source rules removed for IPv4 and IPv6, `Default: deny (incoming)`.
- [x] Verify the routed default policy (2026-11-28, Phase 2): guest egress (`curl -4 https://ubuntu.com` = HTTP 200 from both VMs) and VM-to-VM traffic (`ping 10.20.0.21` from `k8s-cp-01`, 0 % loss) work with UFW `deny (routed)` and the `ALLOW FWD` rules for `10.20.0.0/24`.
- [x] Verify lid-close resilience (2026-11-28: host reachable over SSH with lid closed, `/proc/acpi/button/lid/*/state` = `closed`, uptime continuous; logind `HandleLidSwitch*=ignore` and sleep targets masked). Not yet tested over a longer period or under load.
- [x] Verify libvirt NAT egress, DHCP and DNS for guests with UFW active (2026-11-28, Phase 2): DHCP leases match the reservations (`10.20.0.11`, `10.20.0.21`); egress HTTP 200 via NAT; `getent hosts ubuntu.com` resolves in both VMs. The UFW/libvirt iptables interaction was not inspected in detail; the functional tests pass.
- [x] Evaluate Wi-Fi power saving (`wifi.powersave`) impact on SSH stability (2026-11-28, `wlp63s0`). Power save on, WSL to `homelab` (600 pings): 0 % loss, RTT avg 101.8 ms, median 95.7 ms. Power save off (128 pings, then stopped): 0 % loss, RTT avg 6.4 ms, max 84 ms. Decision: keep power save off. Persistence via `power_management_disable_wifi_powersave` (`wifi.powersave=2` in `/etc/NetworkManager/conf.d/zz-homelab-wifi-powersave.conf`, applied by `host-foundation.yml` on 2026-11-28; `NetworkManager --print-config` shows `wifi.powersave=2`, runtime `Power save: off`).
- [x] Update `docs/inventory.md` with verified post-install facts (2026-11-28, section 3a; items not yet verified are marked as such).
- [x] Nightly power off (2026-12-01): `host-foundation.yml --tags power,kvm` installed `homelab-nightly-poweroff.timer` (`*-*-* 22:00:00` Europe/Berlin, `Persistent=false`, next elapse 22:00 the same day, service inactive) and set `ON_SHUTDOWN=shutdown` plus `SHUTDOWN_TIMEOUT=120` in `/etc/default/libvirt-guests`. The playbook then failed on the existing post-foundation memory assertion (`MemAvailable` 2031 MiB, VMs running, guard 5200 MiB). The power and kvm tasks themselves had already completed (`changed=4`).
- [x] VM autostart (2026-12-01): `vm_autostart` default is `true`. `tofu apply` shut both domains off and then failed (`cannot delete inactive domain with 1 snapshots`, the `pre-bootstrap` snapshots). Domains were started again with `virsh start` and marked autostart with `virsh autostart`. Afterwards both were `running` with `Autostart: enable`, and `tofu plan` reported no changes. Do not apply an autostart change through the libvirt provider while those snapshots exist. A full host power cycle has not been tested.

---

## Phase 2: Virtual Machine Provisioning (OpenTofu + Cloud-Init)

**Status:** Complete (2026-11-28). After the host reboot the VMs were shut off (domain autostart is disabled by design). They were started again via `tofu apply` (saved plan: 2 in-place updates, `running` and the channel `mode = "bind"` attribute). `tofu plan` afterwards reports no changes. Guest interface name is `eth0` after this cold boot (earlier `enp1s0`); addressing is unaffected.

- [x] Fetch and verify the pinned Ubuntu 26.04 LTS cloud image on the WSL2 runner (2026-11-28: `scripts/fetch-cloud-image.sh 20261108`, GPG signature and SHA256 verified).
- [x] Configure gitignored `platform/infra/tofu/envs/homelab/terraform.tfvars` from `terraform.tfvars.example` (public key only, 2026-11-28).
- [x] `tofu init` with locked provider `dmacvicar/libvirt` `0.9.9` (`.terraform.lock.hcl` unchanged).
- [x] Run `tofu plan` (2026-11-28: 11 to add, 0 change, 0 destroy).
- [x] Verify pool start/autostart behavior after a host reboot (2026-11-28: after `sudo reboot`, pool `homelab` and network `k8s-homelab` are `running`/`active` with `Autostart: yes`; domains stay `shut off` because domain autostart is disabled and they are started manually).
- [x] Apply OpenTofu plan (2026-11-28). Pool `homelab`, network `k8s-homelab` (bridge `virbr-k8s`, `10.20.0.0/24`), base volume, root disks, cloud-init ISOs, and domains `k8s-cp-01` (`10.20.0.11`) and `k8s-wk-01` (`10.20.0.21`) created. Two issues were fixed on the way: `cidata_iso` target format `raw` → `iso` in `platform/infra/tofu/modules/libvirt_vm` (provider reports `iso`), and an AppArmor local override for the custom pool path via `kvm_libvirt` (QEMU could not open the disk: `Permission denied`).
- [x] Verify Cloud-Init completion (`cloud-init status`: `done` on both VMs), `swapoff` inside VMs (0 swap entries), and SSH `ProxyJump` access (`ssh -J <ssh_alias> <admin_username>@10.20.0.11`). New host keys were accepted on first connect: the fingerprints are recorded locally and were not verified on the VM consoles.

---

## Phase 3: Kubernetes Node Prerequisites & `kubeadm` Bootstrap

**Status:** Node prerequisites applied (2026-11-28). LFS258 chapter 3 (Installation and Configuration, exercises 3.1–3.5) completed manually on 2026-11-30. Re-applying `k8s-nodes.yml` so `cri-tools` is held on both guests is still open.

- [x] Re-verify the Kubernetes version used by the CKA/CKS exam environment (Linux Foundation FAQ) before pinning packages (2026-11-28: CKA and CKS exam environment run Kubernetes `v1.37`; `pkgs.k8s.io` v1.37 index provides `kubelet`, `kubeadm`, `kubectl` `1.37.3-1.1` for amd64).
- [x] Implement Ansible node prerequisite role `k8s_node_prereq` and playbook `playbooks/k8s-nodes.yml` (2026-11-28: `containerd` `2.2.2-0ubuntu1.2` from the Ubuntu archive with `SystemdCgroup = true`, `overlay`/`br_netfilter` and bridge/forwarding sysctls persisted, swap and cgroup v2 asserted, pinned Kubernetes packages on hold). Offline gate passes. `--check --diff` passes on both nodes. The real run (`playbooks/k8s-nodes.yml`) passed on both nodes after two fixes (check-mode guard for the kubelet install, `/etc/containerd` directory creation). Verified on both guests (2026-11-28): cgroup v2, swap off (0 entries), `SystemdCgroup = true` in `/etc/containerd/config.toml`, `containerd` 2.2.2-0ubuntu1.2 active, `kubelet`/`kubeadm`/`kubectl` `1.37.3-1.1` on hold, `kubelet` enabled and inactive (expected until `kubeadm init`/`join`), modules `overlay` and `br_netfilter` loaded, bridge and forwarding sysctls set to 1, pkgs.k8s.io source `v1.37` signed by `/etc/apt/keyrings/kubernetes-apt-keyring.asc`. The role now pins that key's SHA256 and fingerprint; the guests receive the check on the next `k8s-nodes.yml` apply. The snapshot item below is done; `kubeadm` is not started.
- Decisions (2026-11-28): Kubernetes stays on `v1.37` (exam version). The LFS258 lab is written for `v1.34.2` with a `v1.35` upgrade exercise; the upgrade exercise is adapted to `v1.37` instead of matching the lab's versions. Deviation documented: the lab installs `containerd.io` from Docker's repository; we use the Ubuntu archive `containerd` package (`2.2.2-0ubuntu1.2`).
- Lab differences to resolve: `/etc/hosts` alias `k8scp` is a manual lab step and not yet present on the nodes; lab paths use user `student`, the nodes use the administrative user from `lab.env`.
- CNI decision (2026-11-28): Cilium `1.19.1` as used in LFS258, see [ADR-0006](adr/0006-cilium-cni-plugin.md). Pod CIDR stays `10.244.0.0/16` (ADR-0004), not the course's `192.168.0.0/16`. Cilium memory use on the 2.5 GiB guests is not measured yet.
- Risk: the Kubernetes apt signing key `DE15B14486CD377B9E876E1A234654DA9A296436` expires on 2026-12-29. The role pins this fingerprint and the key's SHA256. Check for a renewed key before the upgrade exercise and update both pins together.
- [x] Create clean pre-bootstrap VM snapshots (`virsh snapshot-create-as`) for rapid exam drill resets (2026-11-29: both domains shut off, internal snapshot `pre-bootstrap` created with the cidata ISO still attached, then started again. `snapshot-list` shows state `shutoff`, location internal. Guest SSH works; `kubeadm init` has still not been run. Revert is not tested).
- [x] Perform initial `kubeadm init` + Cilium CNI deployment + `kubeadm join` (2026-11-30, manual LFS258 chapter 3, no helper playbook). Observed from `k8s-cp-01`: nodes `cp` (control-plane) and `worker` `Ready`, both `v1.37.3`; Cilium agent and operator `Running`; no taints. Exercise 3.3 `crictl config` did not finish: `crictl` was not installed. Afterwards `k8s-cp-01` has `cri-tools` `1.37.0-1.1` unheld and `k8s-wk-01` still has no `crictl`.
- [ ] Re-apply `playbooks/k8s-nodes.yml` so `cri-tools` `1.37.0-1.1` is installed and held on both guests. The role pins it (2026-11-30). The 2026-11-28 apply did not.

---

## Phase 4: CKA & CKS Practice Scenarios

**Status:** Planned. LFS258 chapter 4 (etcd backup and the control-plane upgrade) has not been started (2026-11-30).

- [ ] **CKA Drills:** `etcd` snapshot backup/restore, minor version upgrade drills, broken `kubelet`/static-pod troubleshooting, RBAC/NetworkPolicy/Ingress/Gateway API labs, optional 2-worker scheduling/drain labs (with adjusted VM RAM budget).
- [ ] **CKS Drills:** API server audit policy, Pod Security Admission, AppArmor & seccomp profiles, runtime threat detection (Falco), container/SBOM vulnerability scanning (Trivy), supply-chain admission controls.

---

## Open Decisions

- [ ] **Secrets management:** SOPS with age or Ansible Vault. No secret is stored in the repository yet; local values stay in gitignored files and the password manager. Decide before any secret must live in Git (for example for GitOps).
- [ ] **OpenTofu state backend:** Local state with OpenTofu native state encryption is the candidate. The encryption block was validated with OpenTofu `1.13.10` in a test configuration only. The passphrase source is not decided, and the existing state is not migrated. Reviewed on 2026-11-29 and deliberately left unchanged.
- [ ] **Workstation SSH key passphrase:** `scripts/lab.sh` still creates `id_ed25519` with an empty passphrase when that key is missing. A passphrase would break the non-interactive setup container. Reviewed on 2026-11-29 and deliberately left unchanged.
- [ ] **Per-VM AppArmor disk isolation:** Tried on 2026-11-29 by removing pool-wide `rwk`. `k8s-wk-01` failed to open its overlay and the rule was restored. See [ADR-0009](adr/0009-deny-guest-forwarding-into-home-lan.md).
