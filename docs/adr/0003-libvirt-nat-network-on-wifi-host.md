# ADR-0003: Use Dedicated Libvirt NAT Networking on Wi-Fi Host

- **Status:** Accepted (user decision, 2026-11-28)
- **Date:** 2026-11-28

## Context

The Lenovo Yoga 720-13IKB hypervisor has **no built-in Ethernet interface** and connects to the local FRITZ!Box home network exclusively via an Intel 8265/8275 Wi-Fi client interface (`wlp63s0`).

Virtual machines require reliable IPv4 connectivity to:

- Communicate with each other with full L2/L3 fidelity (`kube-apiserver`, `etcd`, `kubelet`, Calico CNI).
- Download container images and OS packages from the internet.
- Be reachable for SSH and `kubectl` administration from the Windows + WSL2 workstation.

## Decision

Create a dedicated **libvirt NAT network** (`virbr-k8s`) using subnet **`10.20.0.0/24`** (gateway `10.20.0.1`, internal DNS domain **`homelab.internal`**, local-only DNS resolution) with deterministic MAC-to-IP DHCP reservations (`10.20.0.11` for control plane, `10.20.0.21+` for workers).

**Addressing (user-approved 2026-11-28):** the libvirt DHCP host reservations are the single source of truth for guest addresses. Guests use DHCP matched by MAC (cloud-init network-config v2, `dhcp4: true`); no static Netplan addresses are configured. OpenTofu waits for the reserved lease (`wait_for_ip.source = "lease"`). A previous draft combined static Netplan addresses with DHCP reservations, which duplicated the source of truth and left `wait_for_ip` without a lease to observe.

Access VMs from the management workstation via OpenSSH `ProxyJump homelab` and SSH local port forwarding (with optional static FRITZ!Box routing evaluated later only if needed).

## Alternatives & Trade-offs

- **Linux L2 Bridge (`br0`) attached to `wlp63s0`:** Rejected. Standard IEEE 802.11 client stations cannot transmit frames with spoofed VM source MAC addresses (`4addr` / WDS mode is unsupported on standard consumer FRITZ!Box client associations).
- **Proxy ARP / `ebtables` / `ipvlan` L2 workarounds:** Rejected. Fragile across NetworkManager Wi-Fi reconnects, complicates `ufw`/nftables troubleshooting, and violates KISS.
- **Libvirt `route` mode (without NAT):** Requires manual static route configuration on the FRITZ!Box router and breaks if the host's DHCP IP drifts; unnecessary when SSH `ProxyJump` works transparently with zero router changes.

## Consequences

- `net.ipv4.ip_forward = 1` must be persisted on `homelab`, and `ufw` forward/routed policies must allow `virbr-k8s` traffic without dropping VM-to-VM or outbound NAT packets.
- Non-collision of `10.20.0.0/24` with local LAN, WSL2, VPN, Pod (`10.244.0.0/16`), and Service (`10.96.0.0/12`) CIDRs must be verified during the Integration Gate.
- Using `.internal` (`homelab.internal`) avoids mDNS `.local` resolution clashes with `systemd-resolved` and `avahi-daemon`.
