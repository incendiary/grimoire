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
echo '{"mcpServers": {"github": {}},}' > "${JB}"
install install-jetbrains.sh --mcp-path "${JB}" || true
assert "JetBrains: a trailing comma does not lose servers" node -e \
    'const s = require(process.argv[1]).mcpServers; process.exit(s.github && s.grimoire ? 0 : 1)' "${JB}"
echo "${COMMENTED}" > "${JB}"
if install install-jetbrains.sh --mcp-path "${JB}"; then echo "FAIL: JetBrains: accepted an unreadable mcp.json"; failed=1; fi
assert "JetBrains: mcp.json with a comment is unchanged" test "$(cat "${JB}")" = "${COMMENTED}"

# GitHub Copilot for JetBrains uses "servers"; a second "mcpServers" block would be ignored.
echo '{"servers": {"github": {}}}' > "${JB}"
install install-jetbrains.sh --mcp-path "${JB}" || true
assert "JetBrains: adds to an existing servers block" node -e \
    'const c = require(process.argv[1]); process.exit(c.servers.github && c.servers.grimoire.type === "stdio" && !c.mcpServers ? 0 : 1)' "${JB}"

# Junie reads ~/.junie/mcp/mcp.json, key "mcpServers".
install install-jetbrains.sh || true
assert "JetBrains: writes the file and key Junie reads" node -e \
    'process.exit(require(process.argv[1]).mcpServers.grimoire ? 0 : 1)' "${HOME}/.junie/mcp/mcp.json"

# --- VS Code prompt file locations: an object of path to boolean ---
PROMPTS="${TMP}/repo/prompts"
# has SCRIPT: run SCRIPT against the parsed settings.json as "s".
# shellcheck disable=SC2329  # called through assert
has() { node -e "const s = require(process.argv[1]); process.exit($1 ? 0 : 1)" "${CODE}/settings.json" "${PROMPTS}"; }
rm -f "${CODE:?}"/*
echo '{"chat.promptFilesLocations": [{"path": "/mine"}]}' > "${CODE}/settings.json"
install install-vscode.sh --prompt-files-only || true
assert "VS Code: writes prompt locations as an object, keeping the user's" has \
    's["chat.promptFilesLocations"]["/mine"] === true && s["chat.promptFilesLocations"][process.argv[2]] === true'
cp "${REPO}/uninstall-vscode.sh" "${TMP}/repo/"
install uninstall-vscode.sh || true
assert "VS Code: uninstall removes only our prompt location" has \
    's["chat.promptFilesLocations"]["/mine"] === true && !(process.argv[2] in s["chat.promptFilesLocations"])'

# --- Trailing commas are accepted without editing strings ---
rm -f "${CODE:?}"/*
echo '{"regex": "[^,]", "list": [1,],}' > "${CODE}/settings.json"
install install-vscode.sh --prompt-files-only || true
assert "VS Code: install leaves a string containing ,] alone" has 's.regex === "[^,]" && s["chat.promptFilesLocations"]'
printf '{"regex": "[^,]", "chat.promptFilesLocations": {"%s": true},}\n' "${PROMPTS}" > "${CODE}/settings.json"
install uninstall-vscode.sh || true
assert "VS Code: uninstall leaves a string containing ,] alone" has 's.regex === "[^,]" && !s["chat.promptFilesLocations"]'

# --- A file the uninstaller cannot read is reported, not treated as empty ---
echo "${COMMENTED}" > "${CODE}/settings.json"
if install uninstall-vscode.sh; then echo "FAIL: VS Code: uninstall hid a parse failure"; failed=1; fi
assert "VS Code: uninstall reports the unreadable file" grep -q 'cannot parse settings.json' "${TMP}/out"

# --- An MCP policy of "none" stops the MCP install ---
rm -f "${CODE:?}"/*
echo '{"chat.mcp.access": "none"}' > "${CODE}/settings.json"
if install install-vscode.sh; then echo "FAIL: VS Code: ignored chat.mcp.access none"; failed=1; fi
assert "VS Code: does not register MCP when policy is none" test ! -e "${CODE}/mcp.json"

# --- --dry-run builds nothing; a relative --mcp-path is relative to the user's directory ---
rm -f "${CODE:?}"/*
cp "${TMP}/bin/npm" "${TMP}/npm.orig"
printf '#!/bin/sh\ntouch "%s/built"\n' "${TMP}" > "${TMP}/bin/npm"
echo "touch '${TMP}/built'" > "${TMP}/repo/build.sh"
echo '{}' > "${CODE}/settings.json"
bash "${TMP}/repo/install-vscode.sh" --dry-run > "${TMP}/out" 2>&1 || true
bash "${TMP}/repo/install-jetbrains.sh" --dry-run >> "${TMP}/out" 2>&1 || true
assert "--dry-run runs neither npm nor build.sh" test ! -e "${TMP}/built"
cp "${TMP}/npm.orig" "${TMP}/bin/npm"
mkdir -p "${TMP}/cwd"
(cd "${TMP}/cwd" && install install-jetbrains.sh --mcp-path rel.json) || true
assert "JetBrains: relative --mcp-path resolves where the user ran it" test -f "${TMP}/cwd/rel.json"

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
