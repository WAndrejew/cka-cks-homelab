#!/usr/bin/env bash
# Build and run the setup container. It reads lab.env from the working copy and
# secret env files for ADMIN_PASSWORD, then runs scripts/lab.sh.
# Usage: ./scripts/lab-container.sh [--secret-file PATH]... [render]
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IMAGE="${HOMELAB_SETUP_IMAGE:-homelab-setup:local}"
DOCKERFILE="${REPO_ROOT}/container/setup/Containerfile"

die() {
    printf 'ERROR: %s\n' "$1" >&2
    exit 1
}

SECRET_FILES=()
LAB_ARGS=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --secret-file)
            [[ $# -ge 2 ]] || die "--secret-file needs a path"
            [[ -f "$2" ]] || die "secret file not found: $2"
            SECRET_FILES+=("$2")
            shift 2
            ;;
        --)
            shift
            LAB_ARGS+=("$@")
            break
            ;;
        -*)
            die "unknown option: $1"
            ;;
        *)
            LAB_ARGS+=("$1")
            shift
            ;;
    esac
done

[[ -f "${REPO_ROOT}/lab.env" ]] || die "Create lab.env from lab.env.example first."
command -v docker >/dev/null 2>&1 || die "docker is missing"

if [[ -f "${REPO_ROOT}/lab.secrets.env" ]]; then
    SECRET_FILES+=("${REPO_ROOT}/lab.secrets.env")
fi
for file in "${REPO_ROOT}"/secrets/*.env; do
    [[ -f "${file}" ]] || continue
    SECRET_FILES+=("${file}")
done

apply=1
for arg in "${LAB_ARGS[@]}"; do
    [[ "${arg}" == "render" ]] && apply=0
done
if [[ "${apply}" -eq 1 && ${#SECRET_FILES[@]} -eq 0 ]]; then
    die "No secret env file. Copy lab.secrets.env.example to lab.secrets.env and set ADMIN_PASSWORD, or pass --secret-file."
fi

docker build -f "${DOCKERFILE}" -t "${IMAGE}" "${REPO_ROOT}"

run=(
    docker run --rm
    --network host
    --user "$(id -u):$(id -g)"
    -e "HOME=${HOME}"
    -e "USER=$(id -un)"
    -e "LOGNAME=$(id -un)"
    -e "HOMELAB_REPO=${REPO_ROOT}"
    -e HOMELAB_ASSUME_YES=1
    -v "${REPO_ROOT}:${REPO_ROOT}"
    -v "${HOME}/.ssh:${HOME}/.ssh"
    -v "${HOME}/.cache:${HOME}/.cache"
    -w "${REPO_ROOT}"
)

if [[ ${#SECRET_FILES[@]} -gt 0 ]]; then
    index=0
    for file in "${SECRET_FILES[@]}"; do
        run+=(-v "${file}:/run/homelab-secrets/${index}.env:ro")
        index=$((index + 1))
    done
    run+=(-e HOMELAB_SECRET_DIR=/run/homelab-secrets)
fi

if [[ -t 0 && -t 1 ]]; then
    run+=(-it)
fi

run+=("${IMAGE}")
if [[ ${#LAB_ARGS[@]} -gt 0 ]]; then
    run+=("${LAB_ARGS[@]}")
fi

exec "${run[@]}"
