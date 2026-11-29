#!/usr/bin/env bash
# Download a pinned Ubuntu cloud image into a local cache on the OpenTofu runner and
# verify it against the GPG-signed SHA256SUMS published by Canonical.
# Usage: scripts/fetch-cloud-image.sh <serial> [codename] [version] [arch]
# Defaults: resolute 26.04 amd64 (e.g. 20261108 from releases/resolute/release-<serial>/).
# Prints the verified image path for `ubuntu_cloud_image_path` on success. Requires no privileges.

set -euo pipefail

readonly KEYRING="${CLOUD_IMAGE_KEYRING:-/usr/share/keyrings/ubuntu-cloudimage-keyring.gpg}"

usage() {
    printf 'Usage: %s <serial> [codename] [version] [arch]\n' "$(basename "$0")" >&2
    printf '  serial    YYYYMMDD or YYYYMMDD.N\n' >&2
    printf '  codename  default resolute\n' >&2
    printf '  version   default 26.04\n' >&2
    printf '  arch      default amd64\n' >&2
    exit 2
}

[[ $# -ge 1 && $# -le 4 ]] || usage
SERIAL="$1"
CODENAME="${2:-resolute}"
VERSION="${3:-26.04}"
ARCH="${4:-amd64}"
[[ "${SERIAL}" =~ ^[0-9]{8}(\.[0-9]+)?$ ]] || usage
[[ "${CODENAME}" =~ ^[a-z]{3,32}$ ]] || usage
[[ "${VERSION}" =~ ^[0-9]+\.[0-9]+$ ]] || usage
[[ "${ARCH}" =~ ^[a-z0-9]+$ ]] || usage

readonly IMAGE_NAME="ubuntu-${VERSION}-server-cloudimg-${ARCH}.img"
readonly BASE_URL="https://cloud-images.ubuntu.com/releases/${CODENAME}"

for tool in curl gpgv sha256sum; do
    command -v "${tool}" >/dev/null 2>&1 || { printf 'ERROR: %s not found\n' "${tool}" >&2; exit 1; }
done
[[ -r "${KEYRING}" ]] || { printf 'ERROR: keyring %s not readable\n' "${KEYRING}" >&2; exit 1; }

CACHE_DIR="${XDG_CACHE_HOME:-${HOME}/.cache}/homelab/images/${CODENAME}-${SERIAL}"
RELEASE_URL="${BASE_URL}/release-${SERIAL}"
mkdir -p "${CACHE_DIR}"
cd "${CACHE_DIR}"

curl --fail --silent --show-error --location --proto '=https' --tlsv1.2 \
    --output SHA256SUMS "${RELEASE_URL}/SHA256SUMS"
curl --fail --silent --show-error --location --proto '=https' --tlsv1.2 \
    --output SHA256SUMS.gpg "${RELEASE_URL}/SHA256SUMS.gpg"

gpgv --keyring "${KEYRING}" SHA256SUMS.gpg SHA256SUMS >&2

grep -E "^[0-9a-f]{64} [ *]${IMAGE_NAME}\$" SHA256SUMS > "${IMAGE_NAME}.sha256" || {
    printf 'ERROR: %s not listed in signed SHA256SUMS\n' "${IMAGE_NAME}" >&2
    exit 1
}

if ! sha256sum --check --status "${IMAGE_NAME}.sha256" 2>/dev/null; then
    curl --fail --show-error --location --proto '=https' --tlsv1.2 \
        --output "${IMAGE_NAME}.part" "${RELEASE_URL}/${IMAGE_NAME}"
    mv "${IMAGE_NAME}.part" "${IMAGE_NAME}"
    sha256sum --check "${IMAGE_NAME}.sha256" >&2
fi

printf '%s\n' "${CACHE_DIR}/${IMAGE_NAME}"
