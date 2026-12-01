# Infrastructure Inventory

This document separates **verified facts** (from local workstation inspection and immutable hardware discovery prior to OS reinstallation) from **unverified planning assumptions** pending post-installation verification on `homelab`.

Historical pre-reinstall OS and partition details are kept in local, unpublished notes.

---

## 1. Management Workstation (Verified Locally)

| Attribute | Verified Value | Status |
| :--- | :--- | :--- |
| Hostname | *(not published)* | Verified |
| Operating System | Microsoft Windows 11 | Verified |
| Windows CLI Tools | `git` (`2.47.1`), `ssh` (`9.5.6`), `kubectl`, `wsl` | Verified |
| WSL2 Distributions | `Ubuntu` (WSL2, default, running), `Ubuntu-22.04` (stopped), `docker-desktop` | Verified |
| WSL2 (`Ubuntu`) Tools Present | `python3` (`3.12.3`), `jq`, `curl`, `gpgv`, `rsync`, `terraform` (`/usr/bin/terraform`); `tofu` `1.13.10` and `shellcheck` `0.11.0` in `~/.local/bin` (installed 2026-11-28, SHA256-verified) | Verified |
| WSL2 (`Ubuntu`) Python Toolchain | `python3.12-venv` (`3.12.3-1ubuntu0.17`); `~/.venvs/homelab`: `ansible-core 2.21.6`, `ansible-lint 26.11.1`, `yamllint 1.38.0` (hash-locked) | Verified (installed 2026-11-28) |
| WSL2 apt sources | HashiCorp repo key missing (`NO_PUBKEY FC9CA96ACA026560`), STACKIT repo key expired (`EXPKEYSIG 89F290437EACB2AB`) | Verified (unrelated to this repository; not changed) |
| WSL2 `/mnt/c` mount | drvfs/9p without `metadata`; files report `0777` (Ansible ignores `ansible.cfg` there) | Verified |
| WSL2 working copy | `~/src/homelab` (ext4), opened in Cursor via WSL; copied from `C:\dev\tmp\homelab` | Verified (2026-11-28) |

---

## 2. Physical Hypervisor Hardware (`homelab`)

Immutable hardware characteristics verified during the initial hardware discovery:

| Component | Hardware Specification | Operational Impact |
| :--- | :--- | :--- |
| System Model | Lenovo Yoga 720-13IKB (`81C3`, Convertible Laptop) | Built-in battery (`BAT1`) acts as basic UPS; lid switch must be ignored in headless mode |
| Firmware | UEFI BIOS `1YCN37WW(V2.04)`, Secure Boot `disabled` | Intel VT-x (`vmx`) was previously **disabled** in BIOS and **must be enabled & verified** |
| Processor | Intel Core i7-8550U (`1` socket, `4` cores / `8` threads, `1.80–4.00 GHz`, `8 MiB` L3, 15W TDP) | Keep `thermald` active; supports `host-passthrough` for 4–6 vCPUs across 2–3 VMs |
| Memory | `7.5 GiB` usable (`7,843,128 KiB` physical) | Primary sizing bottleneck; requires headless host mode (`multi-user.target`) |
| Storage | `INTEL SSDPEKKF256G8L` NVMe SSD (`256 GB` nominal / `238.5 GiB` raw, `/dev/nvme0n1`) | Fast NVMe I/O suitable for `etcd` fsync latency and thin-provisioned QCOW2 VM overlays |
| Network Adapter | Intel Wireless 8265 / 8275 (`iwlwifi`, interface `wlp63s0`), **no Ethernet port** | Requires libvirt NAT networking (`virbr-k8s`) rather than L2 host bridging |

---

## 3. Historical Planning Assumptions (Before the Integration Gate)

Section 3a is the verified host state. The table below records the planning assumptions from before the gate passed. Do not treat it as the current inventory.

| Area | Planning Assumption | Verification Requirement (Integration Gate) |
| :--- | :--- | :--- |
| Operating System | Ubuntu 26.04.1 LTS, `x86_64`, `cgroup v2` | Check `/etc/os-release` and `/sys/fs/cgroup` (`cgroup2fs`) |
| Operating Mode | Headless server (`multi-user.target`), lid closed | Verify `systemctl get-default` and `logind` lid inhibition |
| Hardware Virtualization | Intel VT-x enabled in UEFI BIOS; `/dev/kvm` device node present | Check `grep -E '(vmx|svm)' /proc/cpuinfo` and `test -c /dev/kvm` |
| Hostname | Installer hostname equals inventory name `homelab` (the repository does not rename hosts) | `host_preflight` asserts `ansible_hostname` |
| Disk Layout | Full 256 GB NVMe SSD (`238.5 GiB` usable) dedicated to Ubuntu (no residual 228 GiB NTFS split); gate minimum `80 GiB` free on `/var/lib` (`>= 120 GiB` recommended) | Check `lsblk -f` and `df -h / /var/lib/libvirt` |
| Memory Availability | `MemTotal >= 7000 MiB`; `MemAvailable >= 5200 MiB` in headless mode; optional host `zram` safety swap (`vm.swappiness=10`) | Check `free -m` and `swapon --show` |
| Host LAN Connectivity | Connected to local FRITZ!Box Wi-Fi; fixed address (`<HOMELAB_LAN_IP>`) via router DHCP reservation (user-provided 2026-11-28; value not stored in Git) | Verify `ip -4 addr`, `ip route`, and DNS resolution |
| SSH Management | Host reachable from WSL2 via SSH alias `homelab` using Ed25519 key authentication; admin user in `sudo` group; new host key fingerprint verified on the console | Verify `ssh -o BatchMode=yes homelab true` from WSL2 |
| VM Subnet Non-Collision | `10.20.0.0/24`, `10.244.0.0/16`, `10.96.0.0/12` overlap no existing route or address | `check_cidr_overlap.py` on WSL2 and `homelab` (via `preflight-gate.sh`) |

---

## 3a. Verified Host State After Phase 1 Apply (2026-11-28)

Facts below were observed on `homelab` after `host-foundation.yml` was applied. Items marked *pending* are not yet verified.

| Area | Verified Value | Evidence |
| :--- | :--- | :--- |
| Operating System | Ubuntu 26.04 LTS (`host_preflight` assertion passed) | Ansible preflight |
| Hardware virtualization | `vmx` present; `/dev/kvm` is `crw-rw----` `root:kvm` | `host_preflight`, `kvm_libvirt` assertion |
| Memory | `MemTotal` 7658 MiB; `MemAvailable` 6871 MiB after headless configuration (guardrail 5632 MiB for VMs) | `free -m` after apply |
| Swap | `zram0` 2 GiB, `zstd`, priority 100; no disk swap; `vm.swappiness=10` | `zramctl`, `swapon --show`, `sysctl` |
| Boot target | `multi-user.target`; `gdm` disabled and inactive; `bluetooth`, `cups`, `cups-browsed`, `ModemManager` disabled | `systemctl get-default`, `systemctl is-enabled` |
| Time synchronization | `chrony` enabled and active (`systemd-timesyncd` not present) | `systemctl is-active chrony` |
| Reboot | Not required (no `/var/run/reboot-required`) | file check |
| Pool directories | `/var/lib/libvirt/pools` `0755`; `/var/lib/libvirt/pools/homelab` `0711`, both `root:root` | `ls -ld` |
| libvirt | `libvirtd` enabled and active; `virsh -c qemu:///system` works; the administrative user is a member of `libvirt` and `kvm` (effective in new sessions) | `systemctl`, `virsh`, `id` |
| libvirt networks | No libvirt network defined (`default` removed); `virbr0` gone; `virbr-k8s` not yet created (OpenTofu, Phase 2) | `virsh net-list --all`, `ip -br addr` |
| Host network | `wlp63s0` `<HOMELAB_LAN_IP>/24`; default gateway `<LAN_GATEWAY>` | `ip -4 -br addr`, `ip route` |
| Wi-Fi power save | `wifi.powersave=2` (disabled) via `/etc/NetworkManager/conf.d/zz-homelab-wifi-powersave.conf`; runtime `Power save: off` on `wlp63s0` (2026-11-28) | `iw dev wlp63s0 get power_save`; `NetworkManager --print-config` |
| SSH daemon hardening | Effective `sshd -T`: `passwordauthentication no`, `permitrootlogin no`, `kbdinteractiveauthentication no`, `pubkeyauthentication yes`; key login works in new sessions | `sudo sshd -T`; `ssh -o BatchMode=yes homelab` |
| UFW | Active; `Default: deny (incoming), allow (outgoing), deny (routed)`; `22/tcp ALLOW IN <LAN_CIDR>` only. Since 2026-11-29 a `DENY FWD` from `10.20.0.0/24` to `<LAN_CIDR>` is listed before the general guest `ALLOW FWD`. That UFW rule does not see the packets: `LIBVIRT_FWO` ACCEPTs them first | `sudo ufw status verbose`; `iptables -S FORWARD` |
| Guest LAN drop | nftables table `homelab_guest_policy`, forward priority `-10`, drops `virbr-k8s` / `10.20.0.0/24` to `<LAN_CIDR>`. Loaded by `homelab-guest-lan-nft.service`. Distribution `nftables.service` stays disabled. Verified 2026-11-29: guest HTTPS 200, VM-to-VM ping 0 % loss, LAN gateway unreachable | `nft list table inet homelab_guest_policy`; guest `curl` and `ping` |
| Nightly power off | `homelab-nightly-poweroff.timer` enabled and active, `OnCalendar=*-*-* 22:00:00`, `Persistent=false`. Next elapse 2026-12-01 22:00 CET. The service unit was inactive. `libvirt-guests`: `ON_SHUTDOWN=shutdown`, `SHUTDOWN_TIMEOUT=120` | `systemctl list-timers`; `grep` on `/etc/default/libvirt-guests` |

---

## 3b. Verified Guest State After Phase 2 Apply (2026-11-28)

Facts below were observed after `tofu apply` and the VM checks. Items marked *pending* are not yet verified.

| Area | Verified Value | Evidence |
| :--- | :--- | :--- |
| Storage pool | `homelab` active, autostart `yes`, path `/var/lib/libvirt/pools/homelab` | `virsh pool-list --all` |
| Pool autostart after host reboot | `homelab` pool and `k8s-homelab` network `running`/`active`, `Autostart: yes` after `sudo reboot` (2026-11-28) | `virsh pool-info`, `virsh net-info` |
| Virtual network | `k8s-homelab` active, autostart `yes`, bridge `virbr-k8s`, `10.20.0.0/24`, gateway `10.20.0.1`, domain `homelab.internal` | `virsh net-list --all`, `tofu output` |
| DHCP leases | `52:54:00:20:00:11` -> `10.20.0.11` (`k8s-cp-01`); `52:54:00:20:00:21` -> `10.20.0.21` (`k8s-wk-01`) | `virsh net-dhcp-leases k8s-homelab` |
| Domains | `k8s-cp-01` and `k8s-wk-01` both `running`; 2 vCPU, 2560 MiB each. Since 2026-12-01 both have `Autostart: enable` (set with `virsh autostart` after `tofu apply` failed on the `pre-bootstrap` snapshots) | `virsh list --all`; `virsh dominfo` |
| Cloud-Init | `status: done` on both VMs | `cloud-init status` via `ssh -J homelab` |
| Swap in VMs | 0 swap entries on both VMs | `swapon --show` |
| Guest egress | HTTP 200 from `https://ubuntu.com` via NAT on both VMs | `curl -4` |
| Guest DNS | `ubuntu.com` resolves on both VMs | `getent hosts` |
| VM-to-VM | `10.20.0.11` -> `10.20.0.21`, 0 % loss | `ping -c 3` |
| SSH access | `ssh -J <ssh_alias> <admin_username>@10.20.0.11` and `.21` work with key login | `ssh -o BatchMode=yes` |
| SSH host keys (guests) | fingerprints recorded locally and not published; accepted on first connect, not compared with the console | `ssh-keygen -lf` on each VM |
| Host AppArmor | Local override `/etc/apparmor.d/local/abstractions/libvirt-qemu` allows `/var/lib/libvirt/pools/homelab/**` (`rwk`). A narrower rule was applied on 2026-11-29; `k8s-wk-01` then failed to open its overlay (`Permission denied`). The `** rwk` rule was restored and the domain started again | file content; `virsh start` |

## 3c. Verified Guest State After Phase 3 Node Prerequisites (2026-11-28)

Facts below were observed after `ansible-playbook playbooks/k8s-nodes.yml` on both guests. At that time `kubeadm init` and `join` had not been run. The cluster built afterwards is in section 3d.

| Area | Verified Value | Evidence |
| :--- | :--- | :--- |
| cgroup | cgroup v2 (`cgroup2fs`) | `stat -fc %T /sys/fs/cgroup` |
| Swap | 0 swap entries | `swapon --noheadings` |
| Kernel modules | `overlay` and `br_netfilter` loaded; persisted in `/etc/modules-load.d/k8s.conf` | `lsmod`, file content |
| Sysctls | `net.bridge.bridge-nf-call-iptables = 1`, `net.bridge.bridge-nf-call-ip6tables = 1`, `net.ipv4.ip_forward = 1` | `sysctl -n` |
| containerd | `2.2.2-0ubuntu1.2` (Ubuntu archive), active and enabled, `SystemdCgroup = true` in `/etc/containerd/config.toml` | `dpkg-query`, `systemctl is-active`, `grep` |
| Kubernetes packages | `kubelet`, `kubeadm`, `kubectl` `1.37.3-1.1` installed and on hold | `dpkg-query`, `apt-mark showhold` |
| kubelet service | enabled, inactive after the restart limit (expected until `kubeadm init`/`join`); `activating (auto-restart)` immediately after a boot | `systemctl is-enabled`, `is-active` |
| Pre-bootstrap snapshot | Internal snapshot `pre-bootstrap` on `k8s-cp-01` and `k8s-wk-01`, created shut off at 2026-11-29 10:18 +0100. Revert not tested | `virsh snapshot-list`, `snapshot-info` |
| Kubernetes apt source | `https://pkgs.k8s.io/core:/stable:/v1.37/deb/`, suite `/`, signed by `/etc/apt/keyrings/kubernetes-apt-keyring.asc`. The role pins SHA256 `7627818cf7bae52f9008c93e8b1f961f53dea11d40891778de216fb1b43be54d` and fingerprint `DE15B14486CD377B9E876E1A234654DA9A296436` (expires 2026-12-29). `k8s-nodes.yml` on 2026-11-29 left the installed key unchanged | `get_url` checksum; `gpg --show-keys` |
| Guest sshd | Drop-in `/etc/ssh/sshd_config.d/10-homelab-hardening.conf` on both guests. `sshd -T` (2026-11-29): `passwordauthentication no`, `permitrootlogin no`, `kbdinteractiveauthentication no`, `pubkeyauthentication yes`. Fresh `BatchMode` login via `ProxyJump` works | `sudo sshd -T`; `ssh -J homelab` |
| Guest UFW | Installed and inactive on both guests | `sudo ufw status` |

## 3d. Cluster after LFS258 Chapter 3 (2026-11-30)

Chapter 3 (exercises 3.1–3.5) was completed manually. Facts below were read from an SSH session on `k8s-cp-01` the same day. Exercise 3.4 and 3.5 workloads were not rechecked after the operator finished the chapter.

| Area | Verified Value | Evidence |
| :--- | :--- | :--- |
| Nodes | `cp` `Ready` control-plane, `worker` `Ready`, both `v1.37.3` | `kubectl get nodes` |
| CNI | Cilium agent, envoy, and operator `Running` on both nodes | `kubectl get pods -A` |
| Taints | none on `cp` or `worker` | `kubectl describe node` |
| `crictl` | Exercise 3.3 `crictl config` failed (`command not found`). Later the same day `k8s-cp-01` had `cri-tools` `1.37.0-1.1` unheld; `k8s-wk-01` had no `crictl`. The role pin is not applied | `crictl`, `dpkg-query`, `apt-mark showhold` |

---

## 4. Planned Virtual Machine Inventory (Target Default Topology)

| Node Name | Role | vCPU | RAM (MiB) | Virtual Disk (QCOW2 Thin) | Planned IP (`virbr-k8s`) | Default Count |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `k8s-cp-01` | Kubernetes Control Plane | `2` | `2560` | `30 GiB` | `10.20.0.11` | `1` (fixed) |
| `k8s-wk-01` | Kubernetes Worker | `2` | `2560` | `40 GiB` | `10.20.0.21` | `1` (`worker_count = 1`) |
| `k8s-wk-02` | Optional 2nd Worker | `2` | *Requires re-budgeting* | `40 GiB` | `10.20.0.22` | `0` (disabled by default) |
