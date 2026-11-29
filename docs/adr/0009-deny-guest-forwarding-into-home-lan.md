# ADR-0009: Deny Guest Forwarding into the Home LAN

- **Status:** Accepted (user decision, 2026-11-29)
- **Date:** 2026-11-29

## Context

The hypervisor UFW policy allows routed traffic from the libvirt NAT subnet `10.20.0.0/24` with no destination limit. NAT already stops the home LAN from initiating connections to the guests. The guests can still initiate connections into the LAN. [ADR-0007](0007-passwordless-sudo-on-lab-guests.md) keeps the guest firewall off, because the LFS258 labs require that.

The libvirt AppArmor local abstraction grants every QEMU process `rwk` on the whole storage pool, so one guest can read and write the other guests' disks.

## Decision

- The hypervisor sets UFW's default routed policy to `deny`.
- A routed deny from `homelab_vm_network_cidr` to `lab.lan_cidr`, bound to `virbr-k8s`, is inserted ahead of the general guest forward allow.
- That UFW rule is not sufficient on its own. libvirt inserts `LIBVIRT_FWO` at the head of `FORWARD` and ACCEPTs the guest subnet there, so packets never reach UFW. The same drop is therefore also installed as nftables table `homelab_guest_policy`, hook `forward`, priority `-10`. The loader deletes and recreates only that table. It does not flush the ruleset and does not enable the distribution `nftables.service`, whose default config would.
- The general forward allow stays in place for internet egress and for VM-to-VM traffic that hits the forward path. DHCP and DNS on the bridge, and return traffic into the VM subnet, stay as they are.
- Do not deny `10.0.0.0/8`. The VM subnet and the pod CIDR `10.244.0.0/16` are inside that block.
- Guest UFW stays off ([ADR-0007](0007-passwordless-sudo-on-lab-guests.md)).
- Per-VM AppArmor disk isolation is not in place. On 2026-11-29 the local abstraction was reduced to directory traversal plus read access to the shared base image. `virt-aa-helper` already listed each overlay as `rwk` in `libvirt-<uuid>.files`, and did not list the cidata ISO. `k8s-wk-01` then failed to start with `Permission denied` on its overlay. The pool-wide `** rwk,` rule was restored and the worker started again. Narrowing that abstraction stays an open follow-up.

## Alternatives & Trade-offs

- **Leaving the unrestricted forward allow:** Rejected. A compromised guest is a pivot into the home LAN.
- **Denying all RFC1918 destinations:** Rejected. A broad `10.0.0.0/8` deny would also cover the VM subnet and the future pod CIDR.
- **Enabling UFW on the guests:** Rejected. The lab material requires a disabled guest firewall, and the hypervisor is the trust boundary.

## Consequences

- A compromised guest can still reach the internet. It cannot open a new connection to the home LAN CIDR. Verified on 2026-11-29 from `k8s-cp-01`: HTTPS to `ubuntu.com` returned 200, ping to `10.20.0.21` had 0 % loss, and a connection to the LAN gateway failed.
- One QEMU process can still read and write every disk in the pool. The 2026-11-29 attempt to remove that grant was rolled back after `k8s-wk-01` failed to start.
