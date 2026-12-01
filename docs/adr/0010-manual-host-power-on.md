# ADR-0010: Power On the Hypervisor Manually

- **Status:** Accepted (user decision, 2026-12-01)
- **Date:** 2026-12-01

## Context

The hypervisor `homelab` (Lenovo Yoga 720-13IKB) has no Ethernet interface. Its only network link is the Intel 8265/8275 Wi-Fi adapter (`wlp63s0`), see [ADR-0003](0003-libvirt-nat-network-on-wifi-host.md).

`homelab-nightly-poweroff.timer` powers the host off every day at 22:00 Europe/Berlin (`platform/infra/ansible/roles/power_management`). The host therefore needs a power-on every morning.

Wake-on-LAN (WoL) would allow a remote power-on. Over the built-in Wi-Fi adapter it is not a verified option: laptop WLAN adapters generally do not wake from a powered-off state (S5), and Wake-on-WLAN is normally limited to suspend. Suspend is masked on this host by design. A USB Ethernet adapter with WoL could be an alternative, but this would change the network architecture of ADR-0003 and has not been tested.

## Decision

- The hypervisor is powered on manually at the laptop (power button).
- No Wake-on-LAN, Wake-on-WLAN or other remote power-on mechanism is configured.
- The nightly power-off at 22:00 stays in place.

## Alternatives & Trade-offs

- **WoL over built-in Wi-Fi:** Rejected for now. Not supported from S5 on this adapter (not verified on the host). Would require suspend, which is masked by design.
- **WoL via USB Ethernet adapter:** Deferred. Needs chipset and BIOS verification (USB power in the off state), plus a new ADR superseding the Wi-Fi-only networking decision.
- **Remove the nightly power-off:** Not chosen. The host would run permanently, with higher power use and heat.
- **Remote power-on via smart plug:** Not evaluated. A hard power cut bypasses the clean ACPI shutdown that `libvirt-guests` expects.

## Consequences

- After each nightly shutdown, the host needs a manual power-on before any SSH or `kubectl` work.
- Remote recovery after a crash or power loss is not possible without physical access.
- Revisit this decision if remote power-on becomes necessary, e.g. with a wired adapter or a verified WoL configuration.
