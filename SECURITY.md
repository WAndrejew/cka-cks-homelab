# Security

This repository builds a single-host Kubernetes homelab for CKA and CKS practice. It is not a production platform. Do not expose the hypervisor or the guests to the public internet.

## Reporting

Report a vulnerability privately through GitHub Security Advisories on `WAndrejew/cka-cks-homelab`. Do not open a public issue for a security report, and do not include passwords, private keys, kubeconfigs, or OpenTofu state.

## Accepted lab boundaries

- Guest sudo is passwordless for the administrative user. Guest UFW stays off. See [ADR-0007](docs/adr/0007-passwordless-sudo-on-lab-guests.md).
- The hypervisor denies new forwarded connections from the VM subnet into the home LAN. Guests can still reach the internet. See [ADR-0009](docs/adr/0009-deny-guest-forwarding-into-home-lan.md).
- Membership of the administrative user in the `libvirt` group is root-equivalent on the hypervisor.
- OpenTofu state encryption and a passphrase on the workstation SSH key are open decisions. They are not implemented. See [docs/roadmap.md](docs/roadmap.md).

## Setup container

`scripts/lab-container.sh` sets `HOMELAB_ASSUME_YES=1` and mounts `~/.ssh` writable, because `scripts/lab.sh` writes the SSH client config and may create a key. The image base is digest-pinned. The image does not contain `lab.env`, secret files, or keys. Secret files are mounted read-only.
