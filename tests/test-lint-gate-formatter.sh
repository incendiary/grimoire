#!/usr/bin/env bash
# test-lint-gate-formatter.sh — lint-gate.sh uses ruff format, or Black where a repo configures it.
set -euo pipefail

GATE="$(cd "$(dirname "$0")/.." && pwd)/clusters/07-devops/py-lint/lint-gate.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT
mkdir -p "${TMP}/bin"
# shellcheck disable=SC2016  # expanded by the stub, not here
printf '#!/bin/sh\necho "$(basename "$0") $*" >> "$LOG"\n' > "${TMP}/bin/ruff"
cp "${TMP}/bin/ruff" "${TMP}/bin/black"
chmod +x "${TMP}/bin/"*

RUFF='ruff format --config include=["*.py", "*.pyi", "*.ipynb"] --check'
failed=0
# check NAME EXPECTED_FORMAT_COMMAND FILE CONTENT [DIRECTORY] [TARGET]
check() {
    local got repo="${TMP}/repo"
    rm -rf "${repo}" "${TMP}/log"
    mkdir -p "${repo}/.github/workflows" "${repo}/src"
    env -u GIT_DIR -u GIT_WORK_TREE git init -q "${repo}"
    printf '%s\n' "$4" > "${repo}/$3"
    (cd "${repo}/${5:-.}" && LOG="${TMP}/log" PATH="${TMP}/bin:${PATH}" /bin/bash "${GATE}" --target "${6:-.}") > /dev/null
    got="$(tail -1 "${TMP}/log")"
    if [[ "${got}" == "$2" ]]; then
        echo "ok: $1"
    else
        echo "FAIL: $1: expected '$2', got '${got}'"
        failed=1
    fi
}

check "no config"             "${RUFF} ."       README.md '# x'
check "isort black profile"   "${RUFF} ."       pyproject.toml 'profile = "black"'
check "commented-out hook"    "${RUFF} ."       .pre-commit-config.yaml '#      - id: black'
check "blacken-docs hook"     "${RUFF} ."       .pre-commit-config.yaml '      - id: blacken-docs'
check "black config"          "black --check ." pyproject.toml '[tool.black]'
check "optional dependency"   "black --check ." pyproject.toml 'dev = ["black>=24"]'
check "black requirement"     "black --check ." requirements-dev.txt 'black==26.10.1'
check "black pre-commit hook" "black --check ." .pre-commit-config.yaml '      - id: black'
check "black in CI"           "black --check ." .github/workflows/ci.yml '      - run: black . --check'
check "from a subdirectory"   "black --check ." pyproject.toml '[tool.black]' src
check "from outside the repo" "black --check ${TMP}/repo" pyproject.toml '[tool.black]' .. "${TMP}/repo"
exit "${failed}"
