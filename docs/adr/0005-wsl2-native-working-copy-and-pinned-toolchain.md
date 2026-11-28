# ADR-0005: Operate from a WSL2-Native Working Copy with a Pinned User-Space Toolchain

- **Status:** Accepted (user decision, 2026-11-28)
- **Date:** 2026-11-28

## Context

The repository was initially edited on the Windows filesystem (`C:\dev\tmp\homelab`) and accessed from WSL2 via `/mnt/c`. Verified on the workstation:

- `/mnt/c` is a drvfs (9p) mount without the `metadata` option; every file and directory reports mode `0777`.
- Ansible ignores `ansible.cfg` located in a world-writable current directory, so inventory, `roles_path`, and `collections_path` are silently lost.
- OpenSSH rejects private keys with open permissions; local OpenTofu state on `/mnt/c` is readable by all Windows processes.
- WSL2 Ubuntu ships Python 3.12.3 without `venv`/`ensurepip`; `tofu`, `ansible-core`, `ansible-lint`, `yamllint`, and `shellcheck` were not installed.

Quality gate results must be reproducible across sessions and machines.

## Decision

1. Live Ansible and OpenTofu operations run from a working copy on the WSL2 ext4 filesystem (`~/src/homelab`), opened in Cursor via the WSL remote integration.
2. Developer tooling is pinned and installed in user space by `scripts/install-dev-toolchain.sh`:
   - OpenTofu `1.13.10` and ShellCheck `0.11.0` as release binaries verified against pinned SHA256 digests (`~/.local/bin`).
   - `ansible-core 2.21.6`, `ansible-lint 26.11.1`, and `yamllint 1.38.0` in a dedicated virtual environment (`~/.venvs/homelab`) from the hash-locked `requirements-dev.txt` (`pip --require-hashes`).
   - Ansible collections pinned exactly in `platform/infra/ansible/requirements.yml` and installed repo-locally into `platform/infra/ansible/collections/` (gitignored).
3. The only privileged prerequisite is `sudo apt-get install -y python3.12-venv`.

## Alternatives & Trade-offs

- **Keep the repository on `/mnt/c` and enable `metadata` in `/etc/wsl.conf`:** Rejected. Requires privileged WSL configuration and a WSL restart, and still mixes Windows and Linux permission semantics.
- **Keep `/mnt/c` and always export `ANSIBLE_CONFIG`:** Retained only for the offline quality gate (`validate-offline.sh` exports it); too fragile for live operations.
- **`uv`-managed Python 3.13 (enables ansible-core 2.22):** Rejected for now to avoid an additional bootstrap dependency; ansible-core 2.21 is supported until November 2027.
- **Distribution packages (`apt install ansible`):** Rejected. Versions lag behind and cannot be pinned per repository.

## Consequences

- The WSL2 ext4 copy (`~/src/homelab`), opened in Cursor via WSL, is the working copy (confirmed 2026-11-28).
- Pins must be bumped deliberately (regenerate `requirements-dev.txt` with `pip-compile --generate-hashes`; update SHA256 digests in the install script).
- ansible-core `2.21.7` (security fix for `ansible-galaxy collection install`) should replace `2.21.6` once released as GA.
