# Homelab Architecture

> **Architecture Status:** Phases 1–3 are applied on the reference host (2026-11-28). LFS258 chapter 3 (`kubeadm init`, Cilium, `kubeadm join`) was completed manually on 2026-11-30.
> Significant technology selections are recorded as ADRs under [`docs/adr/`](adr/README.md).

## 1. Layered System Architecture

The platform is structured into four strictly decoupled layers so each layer can be validated, troubleshot, or reset independently:

```text
+-----------------------------------------------------------------------------------+
| Layer 3: Kubernetes & CKA/CKS Workloads (Manual / Opt-In Automation)              |
| - kubeadm v1.37 (candidate), kubelet, kubectl, cri-tools (crictl)                |
| - Cilium CNI (NetworkPolicy enforcement), CoreDNS, etcd                           |
| - CKA/CKS practice workloads, RBAC, PSS, Audit Logs, Falco/Trivy                  |
+-----------------------------------------------------------------------------------+
| Layer 2: Guest Node OS & Runtime Baseline (Cloud-Init + Future Ansible K8s Roles) |
| - Ubuntu 26.04 Cloud Image, swap disabled, overlay + br_netfilter, k8s sysctls    |
| - containerd (SystemdCgroup = true on cgroup v2), qemu-guest-agent                |
+-----------------------------------------------------------------------------------+
| Layer 1: Virtual Infrastructure Provisioning (OpenTofu + dmacvicar/libvirt v0.9)  |
| - Storage Pool: /var/lib/libvirt/pools/homelab (base image + thin QCOW2 overlays) |
| - Network: virbr-k8s (NAT 10.20.0.0/24, domain homelab.internal, static DHCP)     |
| - Domains: k8s-cp-01 + configurable k8s-wk-01..N + Cloud-Init cidata ISOs         |
+-----------------------------------------------------------------------------------+
| Layer 0: Physical Hypervisor Foundation (Ubuntu 26.04.1 LTS + Ansible Host Roles) |
| - Headless multi-user.target, logind lid-ignore, sleep masked, WiFi powersave=off |
| - Hardened OpenSSH, UFW firewall + net.ipv4.ip_forward=1, host safety zram        |
| - QEMU/KVM (/dev/kvm), libvirtd, thermald                                         |
+-----------------------------------------------------------------------------------+
```

---

## 2. Compute & Memory Resource Budget

Physical constraint: **Intel Core i7-8550U (4C/8T)** and **7.5 GiB (`~7680 MiB`) usable RAM**.

### Default Topology (`worker_count = 1` — Standard Operating Mode)

| Consumer | vCPU | Memory Allocation | Storage Allocation | Notes |
| :--- | :--- | :--- | :--- | :--- |
| Physical Host OS (`homelab` headless) | Shared | `~900 MiB` | `~15–25 GiB` | `multi-user.target` (no GNOME/GDM), `libvirtd`, `systemd`, `thermald` |
| QEMU/KVM Hypervisor Overhead | Shared | `~400 MiB` | Negligible | Per-VM QEMU process + virtio buffers (`~180–200 MiB` per VM) |
| `k8s-cp-01` (Control Plane) | `2` | `2560 MiB` (`2.5 GiB`) | `30 GiB` thin QCOW2 | `kube-apiserver`, `etcd`, `controller-manager`, `scheduler`, Cilium operator |
| `k8s-wk-01` (Worker 1) | `2` | `2560 MiB` (`2.5 GiB`) | `40 GiB` thin QCOW2 | `kubelet`, `containerd`, Cilium agent, practice pods & CKS tools |
| **Total Allocated / Estimated** | **4 vCPU** | **`~6420 MiB` (`~6.27 GiB`)** | **`70 GiB` virtual (`~8–15 GiB` initial physical)** | Leaves **`~1.2 GiB` free physical RAM headroom** + host `zram` safety buffer |

### Optional Two-Worker Topology (`worker_count = 2` — Multi-Node Scheduling Drills Only)

**Warning:** Enabling `worker_count = 2` at the default `2560 MiB` per VM would allocate `7680 MiB` of guest RAM alone, exceeding the `7.5 GiB` physical host capacity and causing immediate host OOM instability.

OpenTofu enforces a `max_total_vm_memory_mib` guardrail (default `5632 MiB` / `5.5 GiB`). To run two workers concurrently for multi-node scheduling, `drain`, or `PodDisruptionBudget` exercises, per-VM memory **must** be explicitly lowered in `terraform.tfvars`:

- `control_plane_memory_mib = 2048`
- `worker_memory_mib = 1792` (`2 × 1792 = 3584 MiB`)
- Total guest RAM: `5632 MiB` (`5.5 GiB`), leaving `~1.5 GiB` for headless host + QEMU overhead (supported by host-only `zram` with `vm.swappiness = 10`).

### Swap Policy Separation

- **Hypervisor (`homelab`):** Optional compressed `zram` swap (`2048 MiB`, `vm.swappiness = 10`) acts purely as an emergency shock absorber for transient QEMU/host memory spikes.
- **Kubernetes Guest VMs (`k8s-*`):** Swap is **strictly disabled** (`swap: size: 0` in Cloud-Init) to match standard `kubelet` expectations and CKA/CKS exam environments.

---

## 3. Storage Architecture

- **Pool Type:** Libvirt directory pool (`homelab`, default path `/var/lib/libvirt/pools/homelab`) residing on the dedicated 256 GB (`238.5 GiB` usable) NVMe root/data filesystem (subject to post-install layout verification).
- **Thin Provisioning Strategy:**
  1. A single read-only **Ubuntu cloud image** (default `resolute` / `26.04` / `amd64`, `ubuntu-26.04-server-cloudimg-amd64.img`), pinned by release serial and verified against Canonical's GPG-signed `SHA256SUMS` on the WSL2 runner (`scripts/fetch-cloud-image.sh`), is uploaded into the pool as base volume `ubuntu-<version>-<arch>-<serial>.qcow2`. The release and the serial in the name guarantee that a new image never silently replaces the backing file of existing overlays. `lab.env` can override the codename, version, architecture, and serial; the defaults stay `resolute`, `26.04`, `amd64`, and `20261108`.
  2. Each VM root volume is created as a copy-on-write `qcow2` overlay referencing the base volume via `backing_store` with `allocation = 0` (sparse), configured with `virtio` block transport and `discard = "unmap"`.
  3. Each VM receives a dedicated `cidata` ISO volume generated via `libvirt_cloudinit_disk`.
- **Snapshot Capability:** Thin `qcow2` volumes allow fast `virsh snapshot-create-as` / `snapshot-revert` cycles before destructive CKA/CKS troubleshooting exercises.

---

## 4. Network Architecture

Because `homelab` connects to the home LAN over Wi-Fi (`wlp63s0`) where 802.11 client frames cannot bridge arbitrary VM MAC addresses without 4-address WDS support, VMs run inside a dedicated routed/NAT libvirt network:

| Network Plane | CIDR / Domain | Gateway / Allocation | Purpose |
| :--- | :--- | :--- | :--- |
| Home Wi-Fi LAN | `<LAN_CIDR>` (router domain, e.g. `fritz.box`) | Router `<LAN_GATEWAY>`; `homelab` = `<HOMELAB_LAN_IP>` via router DHCP reservation (environment-specific, not stored in Git) | Workstation-to-hypervisor SSH & outbound internet access |
| Libvirt VM Network (`k8s-homelab`, bridge `virbr-k8s`) | `10.20.0.0/24` (`homelab.internal`) | Host bridge `10.20.0.1`; DHCP reservations by MAC `10.20.0.11` (CP), `10.20.0.21+` (Workers) as single source of truth; dynamic range `10.20.0.100–10.20.0.199` | Node-to-node communication, `kube-apiserver` (`:6443`), `etcd`, Cilium CNI overlay traffic |
| Kubernetes Pod CIDR | `10.244.0.0/16` (planned) | Managed by Cilium CNI (ADR-0006) | Non-overlapping pod overlay/routed network |
| Kubernetes Service CIDR | `10.96.0.0/12` (planned) | Managed by `kube-apiserver` / `kube-proxy` | ClusterIP virtual services |

> **DNS Domain Selection:** `homelab.internal` (RFC 6762 / ICANN `.internal` reservation) is used instead of `.local` to prevent mDNS (`avahi-daemon` / `systemd-resolved`) resolution conflicts.

### Workstation Connectivity (`Windows / WSL2` → `VMs`)

- **IaC Provisioning:** OpenTofu in WSL2 connects via the URI in `platform/config/lab.generated.json` (`qemu+sshcmd://<admin_username>@<ssh_alias>/system`). That URI is a `dmacvicar/libvirt` transport that uses the system `ssh` binary and `~/.ssh/config`. Ad-hoc `virsh` runs on the host (`ssh <ssh_alias> virsh -c qemu:///system ...`); `qemu+sshcmd://` is not a libvirt URI transport.
- **Direct VM SSH:** OpenSSH `ProxyJump` through `<ssh_alias>` (`ssh k8scp`, `ssh k8swk`, or `ssh -J <ssh_alias> <admin_username>@<guest-ip>`). `./scripts/lab.sh` writes `~/.ssh/config.d/lab.conf`, `k8scp.conf`, and `k8swk.conf`.
- **Remote `kubectl` (Optional):** Reached via SSH local port forward (`ssh -L 6443:10.20.0.11:6443 homelab`) or directly from a shell session on `homelab` / `k8s-cp-01`.

---

## 5. Security Architecture

- **SSH Hardening:** The hypervisor and the guests use the same drop-in: key-only authentication (`PubkeyAuthentication yes`, `PasswordAuthentication no`, `KbdInteractiveAuthentication no`, `PermitRootLogin no`, `X11Forwarding no`). Before hardening, key login is proven over an independent, non-multiplexed connection from the control node. Guest checks use `ProxyJump`, because the VM subnet is not routed from the workstation. The drop-in is validated (`sshd -t` merged, `sshd -T` effective values) with automatic rollback, and the listening port stays with Ubuntu's `ssh.socket` (port 22). Guest UFW stays off.
- **Host Firewall (`ufw` plus nftables):** Default incoming `deny`, outgoing `allow`, routed `deny`. SSH `22/tcp` from the home LAN is allowed before UFW is enabled. `net.ipv4.ip_forward = 1` is set for libvirt NAT. Forwarded guest traffic may go to the internet and to other guests. libvirt's `LIBVIRT_FWO` chain ACCEPTs the guest subnet before UFW sees it, so the home-LAN drop also lives in nftables table `homelab_guest_policy` at forward priority `-10` ([ADR-0009](adr/0009-deny-guest-forwarding-into-home-lan.md)). Guest firewalls stay off ([ADR-0007](adr/0007-passwordless-sudo-on-lab-guests.md)).
- **Privilege Separation:** Administrative user accesses `libvirt` via `libvirt` and `kvm` group membership (`qemu:///system`) rather than running IaC tools as `root`. Membership in `libvirt` is effectively root-equivalent on the hypervisor (domain XML can mount host paths) and is limited to the single admin account.
- **Storage Permissions:** The pool directory uses libvirt's default `root:root 0711`; volumes are managed by `libvirtd`, not by group write access.
- **Guest Disk Isolation (AppArmor):** The local `libvirt-qemu` abstraction still grants `rwk` on the whole pool. A narrower rule was tried on 2026-11-29 and rolled back: `k8s-wk-01` could not open its overlay. See [ADR-0009](adr/0009-deny-guest-forwarding-into-home-lan.md).
- **Unmanaged Defaults:** The libvirt `default` network (`virbr0`, `192.168.122.0/24`) created by the package is neither used nor managed by this repository.
- **Secrets Hygiene:** No private keys, vault passwords, `.tfvars`, or `kubeconfig` files are stored in Git (enforced via `.gitignore` and Ansible/OpenTofu parameterization).
