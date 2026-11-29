# ADR-0008: Run the lab setup from a container

- **Status:** Accepted (user decision, 2026-11-29)
- **Date:** 2026-11-29

## Context

`scripts/lab.sh` depends on a pinned user-space toolchain (`tofu`, `ansible-playbook`, linters) that a fresh shell does not have on `PATH`. Operators also need a place for the hypervisor sudo password that is not `lab.env` and not the image.

## Decision

- `container/setup/Containerfile` builds `homelab-setup:local` with the same pins as `scripts/install-dev-toolchain.sh`. The Ubuntu base image is pinned by digest. The image contains no site config, SSH keys, or passwords.
- `scripts/lab-container.sh` runs that image as the calling user, with the repository, `~/.ssh`, and `~/.cache` mounted at their host paths, and `--network host` so SSH to the hypervisor uses the workstation route.
- Site config stays in `lab.env`. Secrets stay in `lab.secrets.env`, `secrets/*.env`, or files passed with `--secret-file`. Those files are mounted read-only and parsed as `KEY=value`. `ADMIN_PASSWORD` is the hypervisor installer and sudo password.
- The container sets `HOMELAB_ASSUME_YES=1` and applies the same path as `lab.sh`: gate, Ansible host foundation, OpenTofu, node packages. `kubeadm init` and `join` stay manual.
- An apply without `ADMIN_PASSWORD` stops before SSH. `render` does not need the password when `user-data.yaml` already matches.

## Alternatives & Trade-offs

- **Host toolchain only (ADR-0005):** Still valid. The container is an additional runner, not a replacement for the virtualenv.
- **Baking `lab.env` into the image:** Rejected. The image would contain a site address and would go stale on the next edit.
- **Passing the password as `docker -e`:** Rejected. `docker inspect` shows environment variables. The password is read from a mounted file inside the container.

## Consequences

- Docker is required only for this runner. The host virtualenv remains the path in ADR-0005.
- OpenTofu state stays on the host working copy. A container on another machine, without that state, must not apply.
- `HOMELAB_ASSUME_YES=1` applies the saved plan without a second prompt. Read the plan in the output.
- The Integration Gate still requires 5200 MiB available on the hypervisor. Running guests on the reference host fail that check before Ansible or OpenTofu.
