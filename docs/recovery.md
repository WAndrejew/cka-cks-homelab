# Infrastructure Recovery & Rollback Runbook

This document defines operational recovery procedures for physical host lockouts, virtual machine resets during CKA/CKS troubleshooting drills, and clean infrastructure teardown.

---

## 1. Physical Host SSH or Firewall Lockout Recovery

Although `platform/infra/ansible/roles/ssh_firewall` proves key login over an independent connection, validates the merged `sshd` configuration, asserts effective values, rolls back the drop-in automatically on failure, and inserts `ufw allow 22/tcp` before enabling UFW, the physical laptop chassis (`Lenovo Yoga 720-13IKB`) provides immediate local console recovery if Wi-Fi or firewall changes ever interrupt SSH:

1. Open the laptop lid to access the local `tty1` text console (`Ctrl+Alt+F1` or `Ctrl+Alt+F2` in `multi-user.target`) and log in locally as the administrative user from `lab.env`.
2. **Inspect & Roll Back UFW:**

   ```bash
   sudo ufw status numbered
   sudo ufw allow 22/tcp
   # Emergency temporary disable if routed/interface rules misfire:
   sudo ufw disable
   ```

3. **Inspect & Roll Back SSH Drop-In:**

   ```bash
   sudo /usr/sbin/sshd -t
   # Ansible keeps timestamped backups next to the drop-in (10-homelab-hardening.conf.<pid>.<date>~)
   ls -l /etc/ssh/sshd_config.d/
   sudo rm -f /etc/ssh/sshd_config.d/10-homelab-hardening.conf
   sudo systemctl reload ssh.service
   # ssh.socket owns the listening port on Ubuntu 26.04
   systemctl status ssh.socket ssh.service --no-pager
   ```

4. **Check Wi-Fi Association (`NetworkManager`):**

   ```bash
   nmcli device status
   ip -4 addr show wlp63s0
   ```

---

### 1.1 Starting the Hypervisor After the Nightly Power-Off

`homelab-nightly-poweroff.timer` shuts the host down at 22:00 Europe/Berlin. The host has no remote power-on ([ADR-0010](adr/0010-manual-host-power-on.md)):

1. Press the power button on the Lenovo Yoga 720 at the laptop. Wait for the Ubuntu boot to finish.
2. From WSL2, check SSH: `ssh -o BatchMode=yes homelab true`.
3. Check the libvirt state: `ssh homelab "virsh -c qemu:///system list --all"`. The VM autostart state after a full host power cycle is not verified yet (see `docs/roadmap.md`). Start any VM that stays `shut off` manually with `virsh start`.

---

## 2. Temporarily Re-Enabling Graphical Desktop Diagnostics

Because `platform/infra/ansible/roles/headless` switches the default boot target to `multi-user.target` **without** uninstalling desktop packages:

- **Start desktop for current boot only:** `sudo systemctl start display-manager.service`
- **Reclaim RAM back to headless mode:** `sudo systemctl stop display-manager.service`
- **Revert boot target permanently (if ever needed):** `sudo systemctl set-default graphical.target`

---

## 3. Fast VM Snapshot & Revert for CKA/CKS Troubleshooting Drills

Before performing destructive CKA/CKS exercises (`etcd` corruption drills, broken `kubeadm upgrade`, kernel/AppArmor/Falco misconfigurations), take `qcow2` snapshots via `virsh` on the hypervisor. `virsh` runs on `homelab` over SSH; `qemu+sshcmd://` is a provider-only transport and is not valid for `virsh`.

> **Create verified, revert not tested (2026-11-29):** `snapshot-create-as` on shut-off `k8s-cp-01` and `k8s-wk-01` succeeded with the cidata ISO still attached and the qcow2 backing chain in place. Snapshot name `pre-bootstrap`, location internal, state `shutoff`. Do not rely on revert until that cycle has been tested once. Delete this snapshot before `tofu destroy` (Section 3.3).

### 3.1 Create Clean Baseline Snapshot (Shut Down VMs Briefly for Consistent `etcd` State)

```bash
for vm in k8s-cp-01 k8s-wk-01; do
    ssh homelab "virsh -c qemu:///system shutdown ${vm}"
done

# Wait until all VMs report 'shut off'
ssh homelab "virsh -c qemu:///system list --all"

for vm in k8s-cp-01 k8s-wk-01; do
    ssh homelab "virsh -c qemu:///system snapshot-create-as --domain ${vm} --name pre-drill-baseline \
        --description 'Clean node state prior to CKA/CKS drill'"
    ssh homelab "virsh -c qemu:///system start ${vm}"
done
```

### 3.2 Revert to Clean Baseline Snapshot

```bash
for vm in k8s-cp-01 k8s-wk-01; do
    ssh homelab "virsh -c qemu:///system snapshot-revert --domain ${vm} --snapshotname pre-drill-baseline"
    ssh homelab "virsh -c qemu:///system start ${vm}"
done
```

### 3.3 Delete Snapshots to Reclaim NVMe Space

> **Important:** Delete `virsh` snapshots before running `tofu destroy`, otherwise `libvirt` will refuse to undefine a domain that still holds active snapshot metadata.

```bash
for vm in k8s-cp-01 k8s-wk-01; do
    ssh homelab "virsh -c qemu:///system snapshot-delete --domain ${vm} --snapshotname pre-drill-baseline"
done
```

---

## 4. Rebuilding a Single Corrupted Virtual Machine via OpenTofu

If a worker or control-plane VM is intentionally destroyed beyond repair and no snapshot exists, recreate just that node cleanly from the shared base cloud image:

```bash
# Replace worker 1 (root disk + domain)
tofu -chdir=platform/infra/tofu/envs/homelab plan \
    -replace='module.workers["k8s-wk-01"].libvirt_volume.root_disk' \
    -replace='module.workers["k8s-wk-01"].libvirt_domain.vm'

# Apply after reviewing plan and removing old host key from ~/.ssh/known_hosts
ssh-keygen -R 10.20.0.21
```

---

## 5. Serial Console Access to Unreachable Guest VMs

Every VM provisioned by `platform/infra/tofu/modules/libvirt_vm` attaches a `pty` serial console (`ttyS0`). If guest networking or `sshd` inside a VM breaks during a CKA/CKS troubleshooting scenario, attach directly from `homelab`:

```bash
ssh -t homelab "virsh --connect qemu:///system console k8s-cp-01"
# Press Ctrl+] to detach from virsh console
```

---

## 6. Full Virtual Infrastructure Teardown & Stuck Resource Cleanup

### 6.1 Standard Declarative Teardown (Requires User Approval)

1. Remove any manual `virsh` snapshots first (Section 3.3).
2. Preview and execute destroy:

   ```bash
   tofu -chdir=platform/infra/tofu/envs/homelab plan -destroy
   tofu -chdir=platform/infra/tofu/envs/homelab destroy
   ```

### 6.2 Manual Recovery of Orphaned Libvirt Network or Pool

If an interrupted run leaves `k8s-homelab` (`virbr-k8s`) or the `homelab` pool out of sync with OpenTofu state:

```bash
ssh homelab "virsh --connect qemu:///system list --all"
ssh homelab "virsh --connect qemu:///system net-list --all"
ssh homelab "virsh --connect qemu:///system pool-list --all"
```

Reconcile with `tofu refresh` or `tofu import` before resorting to manual `virsh undefine` / `net-undefine`.
