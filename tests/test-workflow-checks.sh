#!/usr/bin/env bash
# test-workflow-checks.sh — the inline checks in validate.yml fail on what they are meant to catch.
# Each step body is read from the workflow and run on a scratch tree, as GitHub runs it (bash -e).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT
mkdir -p "${TMP}/mcp-server"
failed=0

# expect pass|fail STEP_NAME LABEL
expect() {
    local body got=pass
    body=$(python3 -c '
import sys, yaml
steps = yaml.safe_load(open(sys.argv[1]))["jobs"]["checks"]["steps"]
print(next(s["run"] for s in steps if s.get("name", "").startswith(sys.argv[2])))' "${ROOT}/.github/workflows/validate.yml" "$2")
    (cd "${TMP}" && bash -ec "${body}") > /dev/null 2>&1 || got=fail
    if [[ "${got}" == "$1" ]]; then echo "ok: $3"; else echo "FAIL: $3 (expected $1)"; failed=1; fi
}

# shellcheck disable=SC2016  # the scripts under test are literal text
{
BASH32="Scripts must run on macOS bash 3.2"
echo 'echo "${x}" "${y:-a,b}"' > "${TMP}/s.sh"
expect pass "${BASH32}" "bash 3.2: plain expansions"
for op in ',,' ',' '^^' '^'; do
    printf 'echo "${x%s}"\n' "${op}" > "${TMP}/s.sh"
    expect fail "${BASH32}" "bash 3.2: case conversion ${op}"
done
}
rm "${TMP}/s.sh"

echo '{"tools": [' > "${TMP}/mcp-server/registry.json"
expect fail "Every registry entry must point" "unreadable registry: skill check"
expect fail "Every registry entry's script" "unreadable registry: script check"
echo '{"tools": []}' > "${TMP}/mcp-server/registry.json"
expect pass "Every registry entry must point" "readable registry: skill check"
expect pass "Every registry entry's script" "readable registry: script check"
exit "${failed}"
