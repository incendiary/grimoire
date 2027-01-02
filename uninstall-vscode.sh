#!/usr/bin/env bash
set -euo pipefail

# uninstall-vscode.sh — Remove grimoire VS Code integration
#
# What it does:
#   1. Removes grimoire MCP server entry from mcp.json
#   2. Removes grimoire prompts path from settings.json chat.promptFilesLocations
#   3. Optionally deletes generated prompts/ files
#
# Usage:
#   bash uninstall-vscode.sh            # interactive confirmation
#   bash uninstall-vscode.sh --apply    # non-interactive apply
#   bash uninstall-vscode.sh --dry-run  # show what would change

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROMPTS_DIR="${SCRIPT_DIR}/prompts"
# shellcheck source=scripts/install-lib.sh
source "${SCRIPT_DIR}/scripts/install-lib.sh"

AUTO_APPLY=false
DRY_RUN=false

for arg in "$@"; do
    case "${arg}" in
        --apply) AUTO_APPLY=true ;;
        --dry-run) DRY_RUN=true ;;
        --help|-h)
            echo "Usage: bash uninstall-vscode.sh [--apply|--dry-run]"
            echo ""
            echo "  default   Prompt before editing VS Code config files"
            echo "  --apply   Apply without prompting"
            echo "  --dry-run Show what would be removed"
            exit 0
            ;;
        *)
            echo "Unknown flag: ${arg}"
            echo "Usage: bash uninstall-vscode.sh [--apply|--dry-run]"
            exit 1
            ;;
    esac
done

if [[ "${AUTO_APPLY}" == "true" && "${DRY_RUN}" == "true" ]]; then
    echo "ERROR: --apply and --dry-run are mutually exclusive"
    exit 1
fi


VSCODE_USER_DIR="$(detect_vscode_user_dir)"
if [[ -z "${VSCODE_USER_DIR}" ]]; then
    echo "Could not locate VS Code user config directory."
    echo "Remove manually from mcp.json and settings.json if needed."
    exit 0
fi

MCP_PATH="${VSCODE_USER_DIR}/mcp.json"
SETTINGS_PATH="${VSCODE_USER_DIR}/settings.json"

echo "=== grimoire VS Code uninstall ==="
echo "User config: ${VSCODE_USER_DIR}"
echo ""

if [[ "${DRY_RUN}" == "true" ]]; then
    echo "[dry-run] Would remove:"
    [[ -f "${MCP_PATH}" ]] && echo "  - MCP server entry: grimoire (${MCP_PATH})"
    [[ -f "${SETTINGS_PATH}" ]] && echo "  - Prompt path from settings: ${PROMPTS_DIR}"
    if [[ -d "${PROMPTS_DIR}" ]]; then
        echo "  - Generated prompts output: ${PROMPTS_DIR}"
    fi
    exit 0
fi

if [[ "${AUTO_APPLY}" != "true" ]]; then
    printf "Proceed with uninstall from VS Code config? [y/N] "
    read -r response
    if [[ ! "${response}" =~ ^[Yy]$ ]]; then
        echo "Aborted."
        exit 0
    fi
fi

failed=false

# Remove grimoire server from mcp.json
if [[ -f "${MCP_PATH}" ]]; then
  # shellcheck disable=SC2016
    node -e "${JSONC_JS}"'
const fs = require("fs");
const p = process.argv[1];
let data;
try {
  data = parseJsonc(fs.readFileSync(p, "utf8"));
} catch (e) {
  console.error("ERROR: cannot parse mcp.json (it may contain comments), so it was not changed: " + e.message);
  console.error("Remove the grimoire server by hand.");
  process.exit(1);
}
if (data.servers && data.servers.grimoire) {
  delete data.servers.grimoire;
  if (Object.keys(data.servers).length === 0) delete data.servers;
  fs.writeFileSync(p, JSON.stringify(data, null, "\t") + "\n");
  console.log("Removed grimoire MCP server from mcp.json");
} else {
  console.log("No grimoire MCP server entry found in mcp.json");
}
' "${MCP_PATH}" || failed=true
else
    echo "No mcp.json found; skipping MCP removal."
fi

# Remove prompts path from settings.json
if [[ -f "${SETTINGS_PATH}" ]]; then
  # shellcheck disable=SC2016
    node -e "${JSONC_JS}"'
const fs = require("fs");
const p = process.argv[1];
const promptsPath = process.argv[2];
let data;
try {
  data = parseJsonc(fs.readFileSync(p, "utf8"));
} catch (e) {
  console.error("ERROR: cannot parse settings.json (it may contain comments), so it was not changed: " + e.message);
  console.error("Remove the grimoire prompts path by hand.");
  process.exit(1);
}

const key = "chat.promptFilesLocations";
const value = data[key];
let found = false;
if (Array.isArray(value)) {
  data[key] = value.filter(e => (typeof e === "string" ? e : e?.path) !== promptsPath);
  found = data[key].length !== value.length;
} else if (value && typeof value === "object" && promptsPath in value) {
  delete value[promptsPath];
  found = true;
}
if (found) {
  if (Object.keys(data[key]).length === 0) delete data[key];
  fs.writeFileSync(p, JSON.stringify(data, null, 4) + "\n");
  console.log("Removed grimoire prompts path from settings.json");
} else {
  console.log("No grimoire prompts path found in settings.json");
}
' "${SETTINGS_PATH}" "${PROMPTS_DIR}" || failed=true
else
    echo "No settings.json found; skipping prompt path removal."
fi

# Delete generated prompts output
if [[ -d "${PROMPTS_DIR}" ]]; then
    rm -rf "${PROMPTS_DIR:?}"/*
    echo "Deleted generated prompt files in: ${PROMPTS_DIR}"
else
    echo "No prompts directory found; skipping prompt cleanup."
fi

echo ""
if [[ "${failed}" == "true" ]]; then
    echo "Uninstall incomplete: see the errors above."
    exit 1
fi
echo "Uninstall complete."
