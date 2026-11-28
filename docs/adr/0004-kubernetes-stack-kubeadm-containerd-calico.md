# ADR-0004: Use kubeadm, containerd, and Calico on Kubernetes v1.37

- **Status:** Accepted (user decision, 2026-11-28); CNI part (Calico) superseded by [ADR-0006](0006-cilium-cni-plugin.md)
- **Date:** 2026-11-28

## Context

The homelab's primary purpose is hands-on preparation for the Linux Foundation **CKA** and **CKS** exams within a `7.5 GiB` physical host memory ceiling. As of November 2026, both the CKA and CKS exam environments run **Kubernetes `v1.37`**.

## Decision

Standardize the target Kubernetes software stack on:

- **Cluster Lifecycle Tooling:** Upstream **`kubeadm`**, **`kubelet`**, and **`kubectl`** targeting **Kubernetes `v1.37`** (parameterized minor version, installed from `pkgs.k8s.io`).
- **Container Runtime:** **`containerd`** configured with **`SystemdCgroup = true`** matching the unified `cgroup v2` hierarchy of the Ubuntu 26.04 LTS guest nodes.
- **CNI Plugin:** **Calico** (manifest/operator mode tuned for small clusters) with Pod CIDR `10.244.0.0/16`.
- **Default Cluster Topology:** `1` Control Plane (`2 vCPU`, `2560 MiB` RAM) + `1` Worker (`2 vCPU`, `2560 MiB` RAM), with a second worker enabled only when per-VM memory is explicitly re-budgeted within `max_total_vm_memory_mib`.
- **Automation Boundary:** Keep `kubeadm init` / `kubeadm join` decoupled from VM creation so cluster bootstrap, upgrades, and recovery remain repeatable manual practice workflows.

## Alternatives & Trade-offs

- **Lightweight distributions (`k3s`, `MicroK8s`, `RKE2`):** Rejected. Abstract away `/etc/kubernetes/manifests/` static pods, `kubeadm` certificates, `etcd` configuration, and standard CKA/CKS file paths.
- **Flannel CNI:** Rejected. Does not enforce Kubernetes `NetworkPolicy` objects, which are mandatory for both CKA and CKS exam objectives.
- **Cilium CNI:** Viable secondary candidate for eBPF/L7 CKS exploration, but carries higher baseline memory overhead than minimal Calico unless Hubble and extra agents are stripped down. Can be tested in dedicated scenarios after baseline validation.

## Consequences

- Swap must remain disabled inside all Kubernetes VMs.
- Kernel modules (`overlay`, `br_netfilter`) and sysctls (`net.bridge.bridge-nf-call-iptables = 1`, `net.bridge.bridge-nf-call-ip6tables = 1`, `net.ipv4.ip_forward = 1`) must be persisted on guest nodes.
- Target Kubernetes minor version (`1.37`) must be re-confirmed against the official Linux Foundation FAQ right before scheduling an exam or running Phase 3 node setup.
