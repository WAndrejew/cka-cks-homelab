#!/usr/bin/env bash
# Read lab.env and install the lab, or stop with the USB step when the hypervisor is down.
# Secret env files (never committed) supply ADMIN_PASSWORD:
#   lab.secrets.env, secrets/*.env, and every file in ${HOMELAB_SECRET_DIR}.
# Usage: ./scripts/lab.sh [render]
#   render  write generated config only
#   (none)  render, then preflight and apply after confirmation
# HOMELAB_ASSUME_YES=1 skips the confirmation prompts (used by scripts/lab-container.sh).

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${REPO_ROOT}/lab.env"
JSON_FILE="${REPO_ROOT}/platform/config/lab.generated.json"
USER_DATA="${REPO_ROOT}/installer/autoinstall/user-data.yaml"
RENDER="${REPO_ROOT}/scripts/lab_render.py"
SSH_DIR="${HOME}/.ssh/config.d"
SSH_DROPIN="${SSH_DIR}/lab.conf"
ANSIBLE_CONFIG="${REPO_ROOT}/platform/infra/ansible/ansible.cfg"
export ANSIBLE_CONFIG

MODE="${1:-apply}"
if [[ "${MODE}" != "apply" && "${MODE}" != "render" ]]; then
    printf 'Usage: %s [render]\n' "$(basename "$0")" >&2
    exit 2
fi

die() {
    printf 'ERROR: %s\n' "$1" >&2
    exit 1
}

json_get() {
    python3 -c 'import json, sys; print(json.load(open(sys.argv[1], encoding="utf-8"))[sys.argv[2]])' "$JSON_FILE" "$1"
}

assume_yes() {
    case "${HOMELAB_ASSUME_YES:-}" in
        1 | true | TRUE | yes | YES) return 0 ;;
        *) return 1 ;;
    esac
}

confirm() {
    local answer
    if assume_yes; then
        printf '%s [y/N] y\n' "$1"
        return 0
    fi
    [[ -r /dev/tty ]] || die "a terminal is required to approve this step"
    read -r -p "$1 [y/N] " answer </dev/tty
    [[ "${answer}" == "y" || "${answer}" == "Y" ]]
}

# KEY=value only. The file is data, not a shell script.
load_env_file() {
    local file="$1" line key value
    [[ -f "${file}" ]] || return 0
    while IFS= read -r line || [[ -n "${line}" ]]; do
        line="${line%$'\r'}"
        [[ -z "${line}" || "${line}" =~ ^[[:space:]]*# ]] && continue
        [[ "${line}" =~ ^[[:space:]]*([A-Z][A-Z0-9_]*)=(.*)$ ]] || die "invalid line in ${file}"
        key="${BASH_REMATCH[1]}"
        value="${BASH_REMATCH[2]}"
        if [[ "${value}" =~ ^\"(.*)\"$ || "${value}" =~ ^\'(.*)\'$ ]]; then
            value="${BASH_REMATCH[1]}"
        fi
        [[ -n "${value}" ]] || continue
        export "${key}=${value}"
    done <"${file}"
}

load_secret_envs() {
    local file
    load_env_file "${REPO_ROOT}/lab.secrets.env"
    for file in "${REPO_ROOT}"/secrets/*.env; do
        [[ -f "${file}" ]] || continue
        load_env_file "${file}"
    done
    if [[ -n "${HOMELAB_SECRET_DIR:-}" ]]; then
        [[ -d "${HOMELAB_SECRET_DIR}" ]] || die "HOMELAB_SECRET_DIR is not a directory: ${HOMELAB_SECRET_DIR}"
        for file in "${HOMELAB_SECRET_DIR}"/*.env; do
            [[ -f "${file}" ]] || continue
            load_env_file "${file}"
        done
    fi
}

BECOME_PW_FILE=""
cleanup() {
    if [[ -n "${BECOME_PW_FILE}" ]]; then
        rm -f "${BECOME_PW_FILE}"
        BECOME_PW_FILE=""
    fi
}
trap cleanup EXIT

run_playbook() {
    local playbook="$1"
    local -a args=(--diff)
    cleanup
    if [[ -n "${ADMIN_PASSWORD:-}" ]]; then
        BECOME_PW_FILE="$(mktemp)"
        chmod 600 "${BECOME_PW_FILE}"
        printf '%s\n' "${ADMIN_PASSWORD}" >"${BECOME_PW_FILE}"
        args+=(--become-password-file "${BECOME_PW_FILE}")
    else
        args+=(--ask-become-pass)
    fi
    ansible-playbook "${playbook}" "${args[@]}"
    cleanup
}

ensure_identity() {
    local identity pub
    identity="${HOME}/.ssh/id_ed25519"
    if [[ -f "${ENV_FILE}" ]] && grep -Eq '^[[:space:]]*SSH_IDENTITY_FILE=' "${ENV_FILE}"; then
        identity="$(grep -E '^[[:space:]]*SSH_IDENTITY_FILE=' "${ENV_FILE}" | tail -n 1 | cut -d= -f2- | tr -d '[:space:]"'"'"'')"
        identity="${identity/#\~/${HOME}}"
    fi
    [[ -n "${identity}" ]] || identity="${HOME}/.ssh/id_ed25519"
    pub="${identity}.pub"
    if [[ -f "${pub}" ]]; then
        return 0
    fi
    mkdir -p "$(dirname "${identity}")"
    chmod 700 "$(dirname "${identity}")"
    ssh-keygen -t ed25519 -f "${identity}" -N "" -C "homelab-lab" >/dev/null
    printf 'Created SSH key %s\n' "${identity}"
}

ensure_ssh_include() {
    local config="${HOME}/.ssh/config"
    local tmp
    mkdir -p "${HOME}/.ssh/config.d"
    chmod 700 "${HOME}/.ssh" "${HOME}/.ssh/config.d"
    if [[ ! -f "${config}" ]]; then
        printf 'Include config.d/*.conf\n' >"${config}"
    elif ! grep -Eq '^[[:space:]]*Include[[:space:]]+config\.d/\*\.conf[[:space:]]*$' "${config}"; then
        tmp="$(mktemp)"
        {
            printf 'Include config.d/*.conf\n\n'
            cat "${config}"
        } >"${tmp}"
        mv "${tmp}" "${config}"
    fi
    chmod 600 "${config}"
}

user_data_current() {
    local username hostname
    [[ -f "${USER_DATA}" ]] || return 1
    local username hostname locale layout variant
    username="$(json_get admin_username)"
    hostname="$(json_get hypervisor_hostname)"
    locale="$(json_get autoinstall_locale)"
    layout="$(json_get keyboard_layout)"
    variant="$(json_get keyboard_variant)"
    grep -Fq "username: \"${username}\"" "${USER_DATA}" \
        && grep -Fq "hostname: ${hostname}" "${USER_DATA}" \
        && grep -Fq "locale: ${locale}" "${USER_DATA}" \
        && grep -Fq "layout: ${layout}" "${USER_DATA}" \
        && grep -Fq "variant: ${variant}" "${USER_DATA}"
}

write_user_data() {
    local password hash
    if [[ -n "${ADMIN_PASSWORD:-}" ]]; then
        password="${ADMIN_PASSWORD}"
    else
        [[ -r /dev/tty ]] || die "a terminal is required to set the administrator password, or set ADMIN_PASSWORD in lab.secrets.env"
        read -r -s -p "Administrator password (used by the installer and by sudo): " password </dev/tty
        printf '\n' >/dev/tty
    fi
    [[ -n "${password}" ]] || die "password must not be empty"
    hash="$(printf '%s\n' "${password}" | openssl passwd -6 -stdin)"
    password=""
    python3 "${RENDER}" --json "${JSON_FILE}" --user-data-out "${USER_DATA}" --password-hash "${hash}" >/dev/null
    hash=""
}

render_config() {
    [[ -f "${ENV_FILE}" ]] || die "Create lab.env from lab.env.example first (three values), then re-run."
    command -v python3 >/dev/null 2>&1 || die "python3 is required"
    ensure_identity
    local guests_file="${REPO_ROOT}/platform/infra/ansible/inventories/homelab/zz-guests.yml"
    python3 "${RENDER}" --env "${ENV_FILE}" --json-out "${JSON_FILE}" --ssh-config-out "${SSH_DROPIN}" \
        --guest-ssh-dir "${SSH_DIR}" --inventory-out "${guests_file}" >/dev/null
    ensure_ssh_include
    rm -f "${REPO_ROOT}/platform/infra/ansible/inventories/homelab/zz-workers.yml"
    if ! user_data_current; then
        command -v openssl >/dev/null 2>&1 || die "openssl is required to hash the installer password"
        write_user_data
    fi
    printf 'Rendered %s\n' "${JSON_FILE}"
    printf 'Rendered %s\n' "${USER_DATA}"
    printf 'Rendered %s\n' "${SSH_DROPIN}"
    local guest_ssh
    for guest_ssh in k8scp.conf k8swk.conf k8swk-02.conf; do
        if [[ -f "${SSH_DIR}/${guest_ssh}" ]]; then
            printf 'Rendered %s\n' "${SSH_DIR}/${guest_ssh}"
        fi
    done
    printf 'Rendered %s\n' "${guests_file}"
}

print_install_wait() {
    local alias ip hostname
    alias="$(json_get ssh_alias)"
    ip="$(json_get host_ip)"
    hostname="$(json_get hypervisor_hostname)"
    cat <<EOF

${alias} (${ip}) is not reachable yet. Boot the target machine from Ubuntu autoinstall media that contains:

  ${USER_DATA}

The installer sets the hostname to ${hostname}. Reserve ${ip} for that machine on the router.
On the local console, read the host key:

  ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub

Accept it from this workstation only if it matches, then run ./scripts/lab.sh again.
EOF
}

require_tool() {
    command -v "$1" >/dev/null 2>&1 || die "$1 is missing. Run: bash scripts/install-dev-toolchain.sh"
}

load_secret_envs
render_config

if [[ "${MODE}" == "render" ]]; then
    exit 0
fi

if assume_yes && [[ -z "${ADMIN_PASSWORD:-}" ]]; then
    die "HOMELAB_ASSUME_YES is set but ADMIN_PASSWORD is empty. Add it to lab.secrets.env or secrets/*.env."
fi

ALIAS="$(json_get ssh_alias)"
if ! ssh -o BatchMode=yes -o ConnectTimeout=8 -o StrictHostKeyChecking=yes "${ALIAS}" true 2>/dev/null; then
    print_install_wait
    exit 2
fi

require_tool tofu
require_tool ansible-playbook
bash "${REPO_ROOT}/scripts/preflight-gate.sh"

if ! confirm "Apply the hypervisor foundation with Ansible"; then
    printf 'Stopped before Ansible.\n'
    exit 0
fi
run_playbook "${REPO_ROOT}/platform/infra/ansible/playbooks/host-foundation.yml"

if ! confirm "Fetch the cloud image and apply OpenTofu"; then
    printf 'Stopped before OpenTofu.\n'
    exit 0
fi
bash "${REPO_ROOT}/scripts/fetch-cloud-image.sh" \
    "$(json_get ubuntu_cloud_image_serial)" \
    "$(json_get ubuntu_cloud_image_codename)" \
    "$(json_get ubuntu_cloud_image_version)" \
    "$(json_get ubuntu_cloud_image_arch)" >/dev/null
tofu -chdir="${REPO_ROOT}/platform/infra/tofu/envs/homelab" init -input=false
tofu -chdir="${REPO_ROOT}/platform/infra/tofu/envs/homelab" plan -input=false -out=homelab.tfplan
tofu -chdir="${REPO_ROOT}/platform/infra/tofu/envs/homelab" apply -input=false homelab.tfplan

if ! confirm "Apply Kubernetes node packages with Ansible"; then
    printf 'Stopped before node packages.\n'
    exit 0
fi
run_playbook "${REPO_ROOT}/platform/infra/ansible/playbooks/k8s-nodes.yml"

USER_NAME="$(json_get admin_username)"
CP_IP="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1], encoding="utf-8"))["control_plane"]["ipv4"])' "${JSON_FILE}")"
cat <<EOF

Node packages are installed. Cluster bootstrap stays manual:

  ssh -J ${ALIAS} ${USER_NAME}@${CP_IP}
  # kubeadm init, then the CNI, then kubeadm join on the worker
EOF
