#!/usr/bin/env bash
# test-installer-data-loss.sh: installers and uninstallers never destroy the user's own settings or skills.
# Runs copies of the scripts in a temporary HOME, with npm and the build stubbed out.
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT
export HOME="${TMP}/home"
mkdir -p "${TMP}/bin" "${TMP}/repo/scripts" "${TMP}/repo/mcp-server"
cp "${REPO}"/install-*.sh "${TMP}/repo/"
cp "${REPO}/scripts/install-lib.sh" "${TMP}/repo/scripts/"
echo 'exit 0' > "${TMP}/repo/build.sh"
printf '#!/bin/sh\nexit 0\n' > "${TMP}/bin/npm"
# shellcheck disable=SC2016  # expanded by the stub
printf '#!/bin/sh\n[ "$1" = --version ] && { echo v22.0.0; exit; }\nexec "%s" "$@"\n' "$(command -v node)" > "${TMP}/bin/node"
chmod +x "${TMP}/bin/"*
export PATH="${TMP}/bin:${PATH}"

case "$(uname -s)" in
    Darwin) CODE="${HOME}/Library/Application Support/Code/User" ;;
    *)      CODE="${HOME}/.config/Code/User" ;;
esac
mkdir -p "${CODE}"

failed=0
# assert NAME COMMAND...: record whether COMMAND succeeds.
assert() {
    local name="$1"; shift
    if "$@" > /dev/null 2>&1; then echo "ok: ${name}"; else echo "FAIL: ${name}"; cat "${TMP}/out"; failed=1; fi
}
install() { bash "${TMP}/repo/$1" --apply "${@:2}" > "${TMP}/out" 2>&1; }

# --- install-vscode.sh ---
COMMENTED='{ // mine
  "servers": {"github": {}}, "editor.tabSize": 2 }'
echo "${COMMENTED}" > "${CODE}/mcp.json"
echo '{}' > "${CODE}/settings.json"
if install install-vscode.sh; then echo "FAIL: VS Code: accepted an unreadable mcp.json"; failed=1; fi
assert "VS Code: mcp.json with a comment is unchanged" test "$(cat "${CODE}/mcp.json")" = "${COMMENTED}"
assert "VS Code: prints the entry to add" grep -q '"grimoire"' "${TMP}/out"

rm -f "${CODE:?}"/*
echo '{"servers": {"github": {}},}' > "${CODE}/mcp.json"
echo '{"mcp": {"servers": {"postgres": {}, "grimoire": {}}}}' > "${CODE}/settings.json"
install install-vscode.sh || true
assert "VS Code: adds grimoire beside other servers" node -e \
    'const s = require(process.argv[1]).servers; process.exit(s.github && s.grimoire ? 0 : 1)' "${CODE}/mcp.json"
assert "VS Code: backs up mcp.json" ls "${CODE}"/mcp.json.grimoire-*.bak
assert "VS Code: keeps other legacy servers" node -e \
    'const s = require(process.argv[1]).mcp.servers; process.exit(s.postgres && !s.grimoire ? 0 : 1)' "${CODE}/settings.json"

rm -f "${CODE:?}"/*
echo "${COMMENTED}" > "${CODE}/settings.json"
if install install-vscode.sh; then echo "FAIL: VS Code: accepted an unreadable settings.json"; failed=1; fi
assert "VS Code: settings.json with a comment is unchanged" test "$(cat "${CODE}/settings.json")" = "${COMMENTED}"

# --- install-jetbrains.sh ---
JB="${TMP}/jb.json"
echo '{"servers": {"github": {}},}' > "${JB}"
install install-jetbrains.sh --mcp-path "${JB}" || true
assert "JetBrains: a trailing comma does not lose servers" node -e \
    'const s = require(process.argv[1]).servers; process.exit(s.github && s.grimoire ? 0 : 1)' "${JB}"
echo "${COMMENTED}" > "${JB}"
if install install-jetbrains.sh --mcp-path "${JB}"; then echo "FAIL: JetBrains: accepted an unreadable mcp.json"; failed=1; fi
assert "JetBrains: mcp.json with a comment is unchanged" test "$(cat "${JB}")" = "${COMMENTED}"

# --- uninstall-all.sh ---
SKILLS="${HOME}/.claude/skills"
mkdir -p "${SKILLS}/write"
echo mine > "${SKILLS}/write/SKILL.md"
bash "${REPO}/uninstall-all.sh" --apply > "${TMP}/out" 2>&1
assert "uninstall-all: removes the skill" test ! -e "${SKILLS}/write"
assert "uninstall-all: keeps a copy of a skill it did not install" grep -rqx mine "${SKILLS}/.backups/write"
# bash 5 (first on PATH in CI) treats a declared but empty array as unset.
assert "uninstall-all: nothing to remove is not an error" bash "${REPO}/uninstall-all.sh" --apply

exit "${failed}"
