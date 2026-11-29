#!/usr/bin/env bash
# Offline Repository Quality & Syntax Validation Suite
# Runs strictly against local repository files without connecting to infrastructure hosts.
# Pass `--strict` to fail if any optional/external CLI linter is not installed locally.
# Toolchain setup: scripts/install-dev-toolchain.sh (activate ~/.venvs/homelab before running).

set -euo pipefail

STRICT_MODE=false
if [[ "${1:-}" == "--strict" ]]; then
    STRICT_MODE=true
fi

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${REPO_ROOT}"

# Ansible ignores ansible.cfg in world-writable directories (e.g. WSL2 /mnt/c drvfs mounts).
export ANSIBLE_CONFIG="${REPO_ROOT}/platform/infra/ansible/ansible.cfg"

PASS_COUNT=0
SKIP_COUNT=0
FAIL_COUNT=0

report_pass() {
    printf '[PASS]    %s\n' "$1"
    PASS_COUNT=$((PASS_COUNT + 1))
}

report_skip() {
    printf '[SKIPPED] %s\n' "$1"
    SKIP_COUNT=$((SKIP_COUNT + 1))
}

report_fail() {
    printf '[FAIL]    %s\n' "$1" >&2
    FAIL_COUNT=$((FAIL_COUNT + 1))
}

printf '=== Homelab Offline Validation Suite (strict=%s) ===\n\n' "${STRICT_MODE}"

# 1. Line-ending hygiene check (prevent CRLF breaks in WSL2/Linux scripts & Cloud-Init)
CRLF_FILES="$(
    find ansible tofu scripts docs .cursor README.md requirements-dev.in requirements-dev.txt \
        .editorconfig .gitattributes .gitignore .yamllint.yml .ansible-lint \
        \( -path platform/infra/ansible/collections -o -path '*/.terraform' \) -prune -o \
        -type f -exec grep -Il $'\r' {} + 2>/dev/null || true
)"
if [[ -n "${CRLF_FILES}" ]]; then
    report_fail "CRLF line endings detected in: ${CRLF_FILES//$'\n'/, }"
else
    report_pass "LF line-ending check across repository sources and configs"
fi

# 2. Bash syntax check (bash -n only parses its first argument, so check each file)
BASH_SYNTAX_FAILED=()
for script in scripts/*.sh; do
    bash -n "${script}" || BASH_SYNTAX_FAILED+=("${script}")
done
if [[ ${#BASH_SYNTAX_FAILED[@]} -eq 0 ]]; then
    report_pass "Bash syntax check (bash -n, per file: scripts/*.sh)"
else
    report_fail "Bash syntax check failed: ${BASH_SYNTAX_FAILED[*]}"
fi

# 3. ShellCheck static analysis
if command -v shellcheck >/dev/null 2>&1; then
    if shellcheck scripts/*.sh; then
        report_pass "ShellCheck static analysis (scripts/*.sh, $(shellcheck --version | awk '/^version:/ { print $2 }'))"
    else
        report_fail "ShellCheck static analysis (scripts/*.sh)"
    fi
else
    report_skip "shellcheck not installed locally"
fi

# 4. Python syntax check for helper scripts (no bytecode written)
if command -v python3 >/dev/null 2>&1; then
    if find platform/infra/ansible/roles scripts/lab_render.py -name '*.py' -print0 | xargs -0 -r -n1 python3 -c \
        'import ast, sys; ast.parse(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1])'; then
        report_pass "Python syntax check (roles/**/*.py, scripts/lab_render.py)"
    else
        report_fail "Python syntax check (roles/**/*.py, scripts/lab_render.py)"
    fi
else
    report_skip "python3 not available for Python syntax check"
fi

# Ansible and OpenTofu read platform/config/lab.generated.json. Render the offline
# fixture when the operator has not created lab.env yet, and remove it afterwards.
LAB_JSON="${REPO_ROOT}/platform/config/lab.generated.json"
LAB_JSON_CREATED=0
if [[ ! -f "${LAB_JSON}" ]]; then
    if python3 scripts/lab_render.py --offline --json-out "${LAB_JSON}" >/dev/null; then
        LAB_JSON_CREATED=1
    else
        report_fail "Could not render the offline lab JSON fixture"
    fi
fi
cleanup_lab_json() {
    if [[ "${LAB_JSON_CREATED}" == 1 ]]; then
        rm -f "${LAB_JSON}"
    fi
}
trap cleanup_lab_json EXIT

# 5. yamllint (.ansible-lint is passed explicitly because it has no YAML file extension)
if command -v yamllint >/dev/null 2>&1; then
    if yamllint --strict -c .yamllint.yml . .ansible-lint; then
        report_pass "yamllint --strict (.yamllint.yml, $(yamllint --version))"
    else
        report_fail "yamllint --strict (.yamllint.yml)"
    fi
else
    report_skip "yamllint not installed locally"
fi

# 6. Repo-local Ansible collections must match the exact pins in platform/infra/ansible/requirements.yml
if command -v python3 >/dev/null 2>&1 && python3 -c "import yaml" >/dev/null 2>&1; then
    if [[ -d platform/infra/ansible/collections/ansible_collections ]]; then
        if python3 - <<'PY'
import json, pathlib, sys, yaml

root = pathlib.Path("platform/infra/ansible/collections/ansible_collections")
requirements = yaml.safe_load(pathlib.Path("platform/infra/ansible/requirements.yml").read_text(encoding="utf-8"))
ok = True
for item in requirements["collections"]:
    namespace, name = item["name"].split(".")
    manifest = root / namespace / name / "MANIFEST.json"
    installed = None
    if manifest.is_file():
        installed = json.loads(manifest.read_text(encoding="utf-8"))["collection_info"]["version"]
    if installed != item["version"]:
        print(f"{item['name']}: required {item['version']}, installed {installed}", file=sys.stderr)
        ok = False
sys.exit(0 if ok else 1)
PY
        then
            report_pass "Ansible collections match exact pins in platform/infra/ansible/requirements.yml"
        else
            report_fail "Ansible collections differ from platform/infra/ansible/requirements.yml (run scripts/install-dev-toolchain.sh)"
        fi
    else
        report_skip "Repo-local Ansible collections not installed (run scripts/install-dev-toolchain.sh)"
    fi
else
    report_skip "python3 PyYAML module not available for collection pin check"
fi

# 7. Ansible playbook syntax check & ansible-lint (run from repo root so .ansible-lint applies)
if command -v ansible-playbook >/dev/null 2>&1; then
    if ansible-playbook --syntax-check platform/infra/ansible/playbooks/preflight.yml platform/infra/ansible/playbooks/host-foundation.yml platform/infra/ansible/playbooks/k8s-nodes.yml; then
        report_pass "ansible-playbook --syntax-check ($(ansible-playbook --version | head -n 1))"
    else
        report_fail "ansible-playbook --syntax-check"
    fi
else
    report_skip "ansible-playbook not installed locally"
fi

if command -v ansible-lint >/dev/null 2>&1; then
    if ansible-lint platform/infra/ansible/playbooks platform/infra/ansible/roles; then
        report_pass "ansible-lint (production profile)"
    else
        report_fail "ansible-lint (production profile)"
    fi
else
    report_skip "ansible-lint not installed locally"
fi

# 8. OpenTofu formatting, schema validation and offline plan tests (mocked provider)
if command -v tofu >/dev/null 2>&1; then
    if tofu fmt -check -recursive platform/infra/tofu/; then
        report_pass "tofu fmt -check -recursive platform/infra/tofu/ ($(tofu version | head -n 1))"
    else
        report_fail "tofu fmt -check -recursive platform/infra/tofu/"
    fi

    if [[ -d "platform/infra/tofu/envs/homelab/.terraform/providers" ]]; then
        if tofu -chdir=platform/infra/tofu/envs/homelab validate; then
            report_pass "tofu -chdir=platform/infra/tofu/envs/homelab validate"
        else
            report_fail "tofu -chdir=platform/infra/tofu/envs/homelab validate"
        fi

        if tofu -chdir=platform/infra/tofu/envs/homelab test; then
            report_pass "tofu -chdir=platform/infra/tofu/envs/homelab test (mock_provider)"
        else
            report_fail "tofu -chdir=platform/infra/tofu/envs/homelab test (mock_provider)"
        fi
    else
        report_skip "tofu providers not initialized (run 'tofu -chdir=platform/infra/tofu/envs/homelab init -backend=false')"
        report_skip "tofu test requires initialized providers"
    fi
else
    report_skip "tofu not installed locally"
fi

# 9. Secret and state hygiene: nothing committable may contain state, tfvars or private keys
if git -C "${REPO_ROOT}" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    COMMITTABLE="$(git -C "${REPO_ROOT}" ls-files --cached --others --exclude-standard)"
    FORBIDDEN="$(printf '%s\n' "${COMMITTABLE}" \
        | grep -E '(\.tfstate(\..*)?|\.tfplan|(^|/)terraform\.tfvars(\.json)?|\.pem|\.key|(^|/)id_(rsa|ecdsa|ed25519))$' \
        || true)"
    KEY_MATERIAL="$(printf '%s\n' "${COMMITTABLE}" | while IFS= read -r file; do
        [[ -f "${file}" ]] && grep -lE -- '-----BEGIN [A-Z ]*PRIVATE KEY-----' "${file}" 2>/dev/null
    done || true)"
    SECRET_MATERIAL="$(printf '%s\n' "${COMMITTABLE}" | while IFS= read -r file; do
        [[ -f "${file}" ]] || continue
        # Single quotes keep the crypt marker literal for grep. The shell must not expand it.
        # shellcheck disable=SC2016
        if grep -I -qE '\$6\$[A-Za-z0-9./]{16,}' "${file}" \
            || grep -I -qE '^[[:space:]]*ADMIN_PASSWORD=.+' "${file}"; then
            printf '%s\n' "${file}"
        fi
    done || true)"
    if [[ -z "${FORBIDDEN}" && -z "${KEY_MATERIAL}" && -z "${SECRET_MATERIAL}" ]]; then
        report_pass "No state files, tfvars, private keys, or password material among tracked/committable files"
    else
        report_fail "Forbidden committable files: ${FORBIDDEN//$'\n'/, } ${KEY_MATERIAL//$'\n'/, } ${SECRET_MATERIAL//$'\n'/, }"
    fi
else
    report_skip "Not a git work tree; secret/state hygiene check skipped"
fi

printf '\n=== Summary: %d passed, %d skipped, %d failed ===\n' \
    "${PASS_COUNT}" "${SKIP_COUNT}" "${FAIL_COUNT}"

if [[ "${FAIL_COUNT}" -gt 0 ]]; then
    exit 1
fi

if [[ "${STRICT_MODE}" == "true" && "${SKIP_COUNT}" -gt 0 ]]; then
    printf 'Strict mode enabled: failing because %d check(s) were skipped.\n' "${SKIP_COUNT}" >&2
    exit 2
fi
