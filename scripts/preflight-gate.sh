#!/usr/bin/env bash
# Read-Only Post-Installation Integration Gate Verification Script
#
# PURPOSE:
#   Verifies every mandatory Integration Gate requirement after the Ubuntu 26.04.1 LTS
#   reinstallation on the physical 'homelab' host BEFORE any Ansible apply or OpenTofu plan/apply.
#
# SAFETY:
#   - Strictly read-only on both local WSL2 workstation and remote host.
#   - Does NOT execute sudo, install packages, or modify any state.
#   - Remote output is parsed as untrusted data (allowlisted keys, validated values, no eval).
#   - Run ONLY after physical OS installation completes and user authorizes host connection.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CIDR_CHECK="${REPO_ROOT}/platform/infra/ansible/roles/host_preflight/files/check_cidr_overlap.py"

LAB_JSON="${REPO_ROOT}/platform/config/lab.generated.json"
if [[ -f "${LAB_JSON}" ]]; then
    mapfile -t LAB_FIELDS < <(python3 - "${LAB_JSON}" <<'PY'
import json
import sys

data = json.load(open(sys.argv[1], encoding="utf-8"))
defaults = {
    "host_os_id": "ubuntu",
    "host_distribution_version": "26.04",
    "host_arch": "x86_64",
    "host_min_memory_mb": 7000,
    "host_min_available_memory_mb": 5200,
    "host_min_storage_free_gb": 80,
}
for key in ("ssh_alias", "libvirt_bridge", "vm_network_cidr", "kubernetes_pod_cidr", "kubernetes_service_cidr"):
    print(data[key])
for key, fallback in defaults.items():
    print(data.get(key, fallback))
PY
)
    TARGET_HOST="${HOMELAB_SSH_HOST:-${LAB_FIELDS[0]}}"
    VM_BRIDGE="${HOMELAB_VM_BRIDGE:-${LAB_FIELDS[1]}}"
    VM_CIDR="${HOMELAB_VM_CIDR:-${LAB_FIELDS[2]}}"
    POD_CIDR="${HOMELAB_POD_CIDR:-${LAB_FIELDS[3]}}"
    SERVICE_CIDR="${HOMELAB_SERVICE_CIDR:-${LAB_FIELDS[4]}}"
    LAB_OS_ID="${LAB_FIELDS[5]}"
    LAB_OS_VERSION="${LAB_FIELDS[6]}"
    LAB_ARCH="${LAB_FIELDS[7]}"
    LAB_MIN_TOTAL_MEM_MIB="${LAB_FIELDS[8]}"
    LAB_MIN_AVAIL_MEM_MIB="${LAB_FIELDS[9]}"
    LAB_MIN_FREE_DISK_GIB="${LAB_FIELDS[10]}"
else
    TARGET_HOST="${HOMELAB_SSH_HOST:-homelab}"
    VM_BRIDGE="${HOMELAB_VM_BRIDGE:-virbr-k8s}"
    VM_CIDR="${HOMELAB_VM_CIDR:-10.20.0.0/24}"
    POD_CIDR="${HOMELAB_POD_CIDR:-10.244.0.0/16}"
    SERVICE_CIDR="${HOMELAB_SERVICE_CIDR:-10.96.0.0/12}"
    LAB_OS_ID="ubuntu"
    LAB_OS_VERSION="26.04"
    LAB_ARCH="x86_64"
    LAB_MIN_TOTAL_MEM_MIB="7000"
    LAB_MIN_AVAIL_MEM_MIB="5200"
    LAB_MIN_FREE_DISK_GIB="80"
fi
EXPECTED_OS_ID="${HOMELAB_EXPECTED_OS_ID:-${LAB_OS_ID}}"
EXPECTED_OS_VERSION="${HOMELAB_EXPECTED_OS_VERSION:-${LAB_OS_VERSION}}"
EXPECTED_ARCH="${HOMELAB_EXPECTED_ARCH:-${LAB_ARCH}}"
MIN_TOTAL_MEM_MIB="${HOMELAB_MIN_TOTAL_MEM_MIB:-${LAB_MIN_TOTAL_MEM_MIB}}"
MIN_AVAIL_MEM_MIB="${HOMELAB_MIN_AVAIL_MEM_MIB:-${LAB_MIN_AVAIL_MEM_MIB}}"
MIN_FREE_DISK_GIB="${HOMELAB_MIN_FREE_DISK_GIB:-${LAB_MIN_FREE_DISK_GIB}}"

FAILURES=0
WARNINGS=0

gate_ok() {
    printf '[GATE PASS] %s\n' "$1"
}

gate_warn() {
    printf '[GATE WARN] %s\n' "$1"
    WARNINGS=$((WARNINGS + 1))
}

gate_fail() {
    printf '[GATE FAIL] %s\n' "$1" >&2
    FAILURES=$((FAILURES + 1))
}

is_uint() {
    [[ "$1" =~ ^[0-9]+$ ]]
}

printf '=== Homelab Post-Installation Integration Gate (target=%s) ===\n\n' "${TARGET_HOST}"

# 1. Local WSL2 workstation tooling verification
for cmd in ssh python3 tofu ansible-playbook ansible-lint yamllint shellcheck jq; do
    if command -v "${cmd}" >/dev/null 2>&1; then
        gate_ok "Local workstation binary present: ${cmd} ($(command -v "${cmd}"))"
    else
        gate_fail "Missing required workstation binary in WSL2: ${cmd}"
    fi
done

# 2. Local workstation CIDR overlap check (WSL2 network namespace only; Windows-side VPN
#    routes are not visible from WSL2 in NAT mode and must be checked manually)
if LOCAL_OVERLAP="$(python3 "${CIDR_CHECK}" "${VM_CIDR}" "${POD_CIDR}" "${SERVICE_CIDR}" 2>&1)"; then
    gate_ok "WSL2: ${LOCAL_OVERLAP}"
else
    gate_fail "WSL2 CIDR overlap check failed: ${LOCAL_OVERLAP//$'\n'/; }"
fi

# 3. Host key presence and non-interactive SSH connectivity check
RESOLVED_HOST="$(ssh -G "${TARGET_HOST}" 2>/dev/null | awk '/^hostname / { print $2; exit }')"
if KNOWN_KEY="$(ssh-keygen -l -F "${RESOLVED_HOST:-${TARGET_HOST}}" 2>/dev/null | grep -v '^#')" \
    && [[ -n "${KNOWN_KEY}" ]]; then
    printf '[INFO]      known_hosts fingerprint(s) for %s:\n%s\n' "${RESOLVED_HOST}" "${KNOWN_KEY}"
    printf '[INFO]      Compare with the host console: ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub\n'
else
    gate_warn "No known_hosts entry for ${RESOLVED_HOST:-${TARGET_HOST}}; verify the fingerprint on the host console before accepting it"
fi

if SSH_ERR="$(ssh -o BatchMode=yes -o ConnectTimeout=8 "${TARGET_HOST}" 'true' 2>&1)"; then
    gate_ok "Non-interactive SSH key authentication to '${TARGET_HOST}' succeeded"
else
    gate_fail "Cannot connect non-interactively via 'ssh -o BatchMode=yes ${TARGET_HOST}'"
    printf '%s\n' "${SSH_ERR}" >&2
    if [[ "${SSH_ERR}" == *"REMOTE HOST IDENTIFICATION HAS CHANGED"* ]]; then
        printf 'Host key changed (expected after reinstall). Verify the new fingerprint on the host console,\n' >&2
        printf 'then remove the stale entry: ssh-keygen -R %s\n' "${RESOLVED_HOST:-${TARGET_HOST}}" >&2
    fi
    printf '\nAborting remaining remote checks because SSH connectivity failed.\n' >&2
    exit 1
fi

# 4. Single batched read-only remote inspection
REMOTE_REPORT="$(
    ssh -o BatchMode=yes "${TARGET_HOST}" bash -s <<'REMOTE_EOF'
set -euo pipefail
emit() { printf '%s=%s\n' "$1" "$2"; }
yes_no() { if "$@" >/dev/null 2>&1; then printf 'yes'; else printf 'no'; fi; }

emit OS_ID "$(. /etc/os-release && printf '%s' "${ID}")"
emit OS_VERSION "$(. /etc/os-release && printf '%s' "${VERSION_ID}")"
emit ARCH "$(uname -m)"
emit CGROUP_OK "$(yes_no test -f /sys/fs/cgroup/cgroup.controllers)"
emit VMX_OK "$(yes_no grep -Eq '(vmx|svm)' /proc/cpuinfo)"
emit KVM_DEV_OK "$(yes_no test -c /dev/kvm)"
emit MEM_TOTAL_MIB "$(awk '/^MemTotal:/ { printf "%d", $2 / 1024 }' /proc/meminfo)"
emit MEM_AVAIL_MIB "$(awk '/^MemAvailable:/ { printf "%d", $2 / 1024 }' /proc/meminfo)"
emit FREE_DISK_GIB "$(df -BG --output=avail /var/lib | tail -n 1 | tr -dc '0-9')"
emit DEFAULT_TARGET "$(systemctl get-default 2>/dev/null || printf 'unknown')"
emit DEFAULT_ROUTE_DEV "$(ip -4 route show default | awk '{ for (i = 1; i < NF; i++) if ($i == "dev") { print $(i + 1); exit } }')"
emit DNS_OK "$(yes_no getent ahostsv4 cloud-images.ubuntu.com)"
emit HTTPS_OK "$(yes_no curl --silent --head --fail --max-time 10 https://cloud-images.ubuntu.com/)"
emit SUDO_GROUP "$(yes_no grep -qw sudo <<<"$(id -nG)")"
emit SSH_SOCKET "$(systemctl is-active ssh.socket 2>/dev/null || true)"
emit SSH_SERVICE "$(systemctl is-active ssh.service 2>/dev/null || true)"
emit NTP_SYNC "$(timedatectl show --property=NTPSynchronized --value 2>/dev/null || printf 'unknown')"
emit UFW_ACTIVE "$(systemctl is-active ufw.service 2>/dev/null || true)"
REMOTE_EOF
)"

declare -A R=()
while IFS='=' read -r key value; do
    case "${key}" in
        OS_ID | OS_VERSION | ARCH | CGROUP_OK | VMX_OK | KVM_DEV_OK | MEM_TOTAL_MIB | MEM_AVAIL_MIB | \
            FREE_DISK_GIB | DEFAULT_TARGET | DEFAULT_ROUTE_DEV | DNS_OK | HTTPS_OK | SUDO_GROUP | \
            SSH_SOCKET | SSH_SERVICE | NTP_SYNC | UFW_ACTIVE)
            R["${key}"]="${value//[^A-Za-z0-9._-]/}"
            ;;
        *) ;;
    esac
done <<<"${REMOTE_REPORT}"

for key in MEM_TOTAL_MIB MEM_AVAIL_MIB FREE_DISK_GIB; do
    if ! is_uint "${R[${key}]:-}"; then
        gate_fail "Remote value ${key} is missing or not numeric"
        R["${key}"]=0
    fi
done

if [[ "${R[OS_ID]:-}" == "${EXPECTED_OS_ID}" && "${R[OS_VERSION]:-}" == "${EXPECTED_OS_VERSION}" && "${R[ARCH]:-}" == "${EXPECTED_ARCH}" ]]; then
    gate_ok "Remote OS verified: ${R[OS_ID]} ${R[OS_VERSION]} (${R[ARCH]})"
else
    gate_fail "Unexpected remote OS: ${R[OS_ID]:-?} ${R[OS_VERSION]:-?} (${R[ARCH]:-?}); expected ${EXPECTED_OS_ID} ${EXPECTED_OS_VERSION} ${EXPECTED_ARCH}"
fi

if [[ "${R[CGROUP_OK]:-}" == "yes" ]]; then
    gate_ok "Unified cgroup v2 hierarchy active on remote host"
else
    gate_fail "Unified cgroup v2 (/sys/fs/cgroup/cgroup.controllers) missing on remote host"
fi

if [[ "${R[VMX_OK]:-}" == "yes" ]]; then
    gate_ok "CPU hardware virtualization flag (vmx/svm) present in /proc/cpuinfo"
else
    gate_fail "CPU virtualization flag missing - enable Intel Virtual Technology (VT-x) in UEFI BIOS"
fi

if [[ "${R[KVM_DEV_OK]:-}" == "yes" ]]; then
    gate_ok "/dev/kvm character device present"
else
    gate_fail "/dev/kvm character device missing"
fi

if ((R[MEM_TOTAL_MIB] >= MIN_TOTAL_MEM_MIB)); then
    gate_ok "Total physical RAM: ${R[MEM_TOTAL_MIB]} MiB (>= ${MIN_TOTAL_MEM_MIB} MiB)"
else
    gate_fail "Total physical RAM too low: ${R[MEM_TOTAL_MIB]} MiB (< ${MIN_TOTAL_MEM_MIB} MiB)"
fi

if ((R[MEM_AVAIL_MIB] >= MIN_AVAIL_MEM_MIB)); then
    gate_ok "Available host RAM: ${R[MEM_AVAIL_MIB]} MiB (>= ${MIN_AVAIL_MEM_MIB} MiB, boot target=${R[DEFAULT_TARGET]:-?})"
elif [[ "${R[DEFAULT_TARGET]:-}" == "graphical.target" ]]; then
    gate_warn "Available host RAM ${R[MEM_AVAIL_MIB]} MiB < ${MIN_AVAIL_MEM_MIB} MiB with graphical.target; re-checked after the headless role"
else
    gate_fail "Available host RAM too low: ${R[MEM_AVAIL_MIB]} MiB (< ${MIN_AVAIL_MEM_MIB} MiB, boot target=${R[DEFAULT_TARGET]:-?})"
fi

if ((R[FREE_DISK_GIB] >= MIN_FREE_DISK_GIB)); then
    gate_ok "Available storage on /var/lib: ${R[FREE_DISK_GIB]} GiB (>= ${MIN_FREE_DISK_GIB} GiB)"
else
    gate_fail "Insufficient storage on /var/lib: ${R[FREE_DISK_GIB]} GiB (< ${MIN_FREE_DISK_GIB} GiB)"
fi

if [[ -n "${R[DEFAULT_ROUTE_DEV]:-}" ]]; then
    gate_ok "Remote default IPv4 route via ${R[DEFAULT_ROUTE_DEV]}"
else
    gate_fail "Remote host has no default IPv4 route"
fi

if [[ "${R[DNS_OK]:-}" == "yes" && "${R[HTTPS_OK]:-}" == "yes" ]]; then
    gate_ok "Remote DNS resolution and HTTPS egress to cloud-images.ubuntu.com"
else
    gate_fail "Remote DNS (${R[DNS_OK]:-?}) or HTTPS egress (${R[HTTPS_OK]:-?}) to cloud-images.ubuntu.com failed"
fi

if [[ "${R[SUDO_GROUP]:-}" == "yes" ]]; then
    gate_ok "Remote user is a member of the sudo group (privileges are NOT exercised by this gate)"
else
    gate_fail "Remote user is not in the sudo group; Ansible become will fail"
fi

if [[ "${R[NTP_SYNC]:-}" == "yes" ]]; then
    gate_ok "Remote clock is NTP-synchronized"
else
    gate_warn "Remote clock NTP synchronization: ${R[NTP_SYNC]:-unknown}"
fi

printf '[INFO]      ssh.socket=%s ssh.service=%s ufw.service=%s\n' \
    "${R[SSH_SOCKET]:-unknown}" "${R[SSH_SERVICE]:-unknown}" "${R[UFW_ACTIVE]:-unknown}"

# 5. Remote CIDR overlap check using the same script as the Ansible preflight
if REMOTE_OVERLAP="$(ssh -o BatchMode=yes "${TARGET_HOST}" python3 - --exclude-dev "${VM_BRIDGE}" \
    "${VM_CIDR}" "${POD_CIDR}" "${SERVICE_CIDR}" <"${CIDR_CHECK}" 2>&1)"; then
    gate_ok "Remote: ${REMOTE_OVERLAP}"
else
    gate_fail "Remote CIDR overlap check failed: ${REMOTE_OVERLAP//$'\n'/; }"
fi

printf '\n=== Integration Gate Result: %d failure(s), %d warning(s) ===\n' "${FAILURES}" "${WARNINGS}"
if ((FAILURES > 0)); then
    printf 'BLOCKED: Resolve all gate failures and re-run before infrastructure deployment.\n' >&2
    exit 1
fi

printf 'READY FOR USER APPROVAL: Technical gate checks passed. Obtain explicit user sign-off before Phase 1.\n'
