# ADR-0007: Passwordless sudo for the Administrative User on Lab Guests

- **Status:** Accepted (user decision, 2026-11-28)
- **Date:** 2026-11-28

## Context

The `libvirt_vm` OpenTofu module provisions the Kubernetes guests (`k8s-cp-01`, `k8s-wk-01`) with the administrative user from `lab.env` and `sudo: ALL=(ALL) NOPASSWD:ALL`. The host installer profile (`installer/autoinstall/user-data.yaml`, rendered by `scripts/lab.sh`) instead requires a sudo password for the same administrative user.

The guests are disposable lab nodes. Kubernetes administration drills (`kubeadm`, `systemctl`, package and certificate work) need frequent privileged commands. Access to the guests is key-only over `ProxyJump` through the hypervisor. The guests sit on the NAT network `virbr-k8s` (`10.20.0.0/24`), which is not routed to the home LAN.

## Decision

- Guest VMs keep `NOPASSWD` for the administrative user from `lab.env`.
- The hypervisor keeps the sudo password requirement. It is the trust anchor for the lab and is not disposable.
- This ADR applies to the lab only. It does not apply to any system reachable beyond the lab network.

## Alternatives & Trade-offs

- **sudo with password on guests:** Rejected for now. Every `ansible-playbook --become` and every drill would need interactive input. The security gain is small if key-only SSH is the only way in.
- **Time-limited sudo (`timestamp_timeout`):** Possible later. Not needed for the current drills.
- **Separate restricted user for security drills:** Planned for CKS practice where privilege restriction is itself the exercise. This does not replace the admin user.

## Consequences

- Any process that runs as the administrative user on a guest obtains root without a password. Treat a compromised guest as fully compromised.
- Mitigations in place: SSH is key-only (`passwordauthentication no`, `permitrootlogin prohibit-password`, verified via `sshd -T` on both guests); guests are on the isolated NAT network `virbr-k8s`.
- Guest UFW is inactive by design, because the LFS258 lab requires disabled firewalls. This is an additional accepted risk on the isolated lab network.
- Revisit this ADR before any guest runs workloads that are not lab exercises, or before CKS drills that depend on restricted privileges.
- Verified on 2026-11-28 (read-only): `sudo -n` succeeds for the administrative user on both guests; `sshd -T` reports `passwordauthentication no` on both guests.
