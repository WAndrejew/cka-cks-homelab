#!/usr/bin/env bash
# Run scripts/lab.sh from the mounted working copy. The toolchain is on PATH.
set -euo pipefail

repo="${HOMELAB_REPO:-/workspace}"
[[ -f "${repo}/scripts/lab.sh" ]] || {
    printf 'ERROR: %s/scripts/lab.sh is missing. Mount the repository at HOMELAB_REPO.\n' "${repo}" >&2
    exit 1
}

cd "${repo}"
exec ./scripts/lab.sh "$@"
