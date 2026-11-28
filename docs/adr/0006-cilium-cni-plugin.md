# ADR-0006: Use Cilium as the CNI Plugin

- **Status:** Accepted (user decision, 2026-11-28); supersedes the CNI part of ADR-0004
- **Date:** 2026-11-28

## Context

ADR-0004 selected Calico as the CNI plugin with Pod CIDR `10.244.0.0/16`. The LFS258 course material used for the exercises installs Cilium `1.19.1` and uses it for the NetworkPolicy exercises. Using the same CNI avoids differences in installation steps, expected pod output, and network debugging while working through the course.

ADR-0004 rated Cilium's baseline memory overhead higher than Calico's. This has not been measured on the `2.5 GiB` guest nodes.

## Decision

- **CNI plugin:** Cilium, version `1.19.1` (the version used by the LFS258 course), rendered as a manifest and applied manually during the bootstrap exercise.
- **Pod CIDR:** `10.244.0.0/16` as defined in ADR-0004. The course uses `192.168.0.0/16`; this deviation is intentional because `192.168.0.0/16` overlaps typical home LAN ranges inside the `192.168.0.0/16` block.
- **IPAM:** Cilium must allocate pod addresses from the kubeadm Pod CIDR. The Cilium default (`10.0.0.0/8`) overlaps the VM network `10.20.0.0/24` and must not be used.
- **kube-proxy:** Not changed by this ADR. Kube-proxy stays as installed by kubeadm unless a later decision replaces it.

## Alternatives & Trade-offs

- **Calico (ADR-0004):** Remains the documented fallback. Lower baseline overhead, same NetworkPolicy objectives. Rejected for now because the course material and its expected outputs are based on Cilium.
- **Hubble and Hubble UI:** Not part of this decision. Disabled by default to limit memory use; to be verified after bootstrap.

## Consequences

- Cilium memory use per node (agent and operator) must be measured after the bootstrap exercise. If the `2.5 GiB` guests become unstable, this decision is revisited via a superseding ADR (reduced Cilium mode or return to Calico).
- Pod CIDR and Cilium IPAM must match before `kubeadm init`. Changing them later requires rebuilding the cluster.
- The Cilium manifest must be pinned to `1.19.1`. CNI upgrades follow the course's upgrade procedure for the CNI DaemonSet.
- The Cilium manifest has not been generated or applied yet; this ADR records the decision only.
