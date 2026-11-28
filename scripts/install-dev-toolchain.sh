#!/usr/bin/env bash
# Install the pinned, user-space developer toolchain for this repository (WSL2 / Ubuntu 24.04).
# Usage: scripts/install-dev-toolchain.sh [tofu] [shellcheck] [python] [collections]   (default: all)
#
# Privileged prerequisite for the 'python' step (run once, manually, after review):
#   sudo apt-get install -y python3.12-venv
# Everything else installs without privileges into ~/.local/bin, ~/.venvs/homelab and
# platform/infra/ansible/collections/ (gitignored). Downloads are verified against pinned SHA256 digests.

set -euo pipefail

readonly TOFU_VERSION="1.13.10"
readonly TOFU_SHA256="f606b6117ee03177374806d56d580bde7b512aff69f86d2b9f3148dced4ca375"
readonly SHELLCHECK_VERSION="0.11.0"
readonly SHELLCHECK_SHA256="8c3be12b05d5c177a04c29e3c78ce89ac86f1595681cab149b65b97c4e227198"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN_DIR="${HOMELAB_BIN_DIR:-${HOME}/.local/bin}"
VENV_DIR="${HOMELAB_VENV:-${HOME}/.venvs/homelab}"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "${WORK_DIR}"' EXIT

download() {
    curl --fail --silent --show-error --location --proto '=https' --tlsv1.2 --output "$2" "$1"
}

verify_sha256() {
    printf '%s  %s\n' "$1" "$2" | sha256sum --check --quiet -
}

install_tofu() {
    if [[ -x "${BIN_DIR}/tofu" ]] && "${BIN_DIR}/tofu" version | head -n 1 | grep -qx "OpenTofu v${TOFU_VERSION}"; then
        printf 'tofu %s already installed\n' "${TOFU_VERSION}"
        return
    fi
    local archive="tofu_${TOFU_VERSION}_linux_amd64.tar.gz"
    download "https://github.com/opentofu/opentofu/releases/download/v${TOFU_VERSION}/${archive}" \
        "${WORK_DIR}/${archive}"
    verify_sha256 "${TOFU_SHA256}" "${WORK_DIR}/${archive}"
    tar -xzf "${WORK_DIR}/${archive}" -C "${WORK_DIR}" tofu
    install -D -m 0755 "${WORK_DIR}/tofu" "${BIN_DIR}/tofu"
    printf 'Installed %s\n' "$("${BIN_DIR}/tofu" version | head -n 1)"
}

install_shellcheck() {
    if [[ -x "${BIN_DIR}/shellcheck" ]] \
        && "${BIN_DIR}/shellcheck" --version | grep -qx "version: ${SHELLCHECK_VERSION}"; then
        printf 'shellcheck %s already installed\n' "${SHELLCHECK_VERSION}"
        return
    fi
    local archive="shellcheck-v${SHELLCHECK_VERSION}.linux.x86_64.tar.xz"
    download "https://github.com/koalaman/shellcheck/releases/download/v${SHELLCHECK_VERSION}/${archive}" \
        "${WORK_DIR}/${archive}"
    verify_sha256 "${SHELLCHECK_SHA256}" "${WORK_DIR}/${archive}"
    tar -xJf "${WORK_DIR}/${archive}" -C "${WORK_DIR}" "shellcheck-v${SHELLCHECK_VERSION}/shellcheck"
    install -D -m 0755 "${WORK_DIR}/shellcheck-v${SHELLCHECK_VERSION}/shellcheck" "${BIN_DIR}/shellcheck"
    printf 'Installed shellcheck %s\n' "${SHELLCHECK_VERSION}"
}

install_python_tools() {
    if ! python3 -c 'import ensurepip' >/dev/null 2>&1; then
        printf 'ERROR: python3 venv support missing. Run once: sudo apt-get install -y python3.12-venv\n' >&2
        exit 1
    fi
    [[ -x "${VENV_DIR}/bin/python" ]] || python3 -m venv "${VENV_DIR}"
    "${VENV_DIR}/bin/python" -m pip install --quiet --require-hashes --no-deps \
        -r "${REPO_ROOT}/requirements-dev.txt"
    printf 'Installed Python tools into %s (activate: source %s/bin/activate)\n' "${VENV_DIR}" "${VENV_DIR}"
}

install_collections() {
    [[ -x "${VENV_DIR}/bin/ansible-galaxy" ]] || {
        printf 'ERROR: %s/bin/ansible-galaxy missing; run the python step first\n' "${VENV_DIR}" >&2
        exit 1
    }
    ANSIBLE_CONFIG="${REPO_ROOT}/platform/infra/ansible/ansible.cfg" "${VENV_DIR}/bin/ansible-galaxy" collection install \
        -r "${REPO_ROOT}/platform/infra/ansible/requirements.yml" -p "${REPO_ROOT}/platform/infra/ansible/collections"
}

STEPS=("$@")
[[ ${#STEPS[@]} -gt 0 ]] || STEPS=(tofu shellcheck python collections)

for step in "${STEPS[@]}"; do
    case "${step}" in
        tofu) install_tofu ;;
        shellcheck) install_shellcheck ;;
        python) install_python_tools ;;
        collections) install_collections ;;
        *)
            printf 'Unknown step: %s\n' "${step}" >&2
            exit 2
            ;;
    esac
done

case ":${PATH}:" in
    *":${BIN_DIR}:"*) ;;
    *) printf 'NOTE: add %s to PATH (Ubuntu ~/.profile does this on next login if it exists)\n' "${BIN_DIR}" ;;
esac
