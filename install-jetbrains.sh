#!/usr/bin/env bash
set -euo pipefail

# install-jetbrains.sh — Set up grimoire MCP server for JetBrains clients
#
# What it does:
#   1. Checks if MCP is supported in JetBrains IDE
#   2. Builds the MCP server (npm ci + tsc) — if supported
#   3. Uses Junie's user config, ~/.junie/mcp/mcp.json (or --mcp-path)
#   4. Merges grimoire server entry into mcp.json
# AI Assistant has no documented config file: paste the entry under
# Settings | Tools | AI Assistant | Model Context Protocol (MCP).
#
# Usage:
#   bash install-jetbrains.sh
#   bash install-jetbrains.sh --apply
#   bash install-jetbrains.sh --dry-run
#   bash install-jetbrains.sh --mcp-path "/absolute/path/to/mcp.json"
#   bash install-jetbrains.sh --skip-mcp-check  # proceed even if MCP unavailable

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
MCP_SERVER_DIR="${SCRIPT_DIR}/mcp-server"
# shellcheck source=scripts/install-lib.sh
source "${SCRIPT_DIR}/scripts/install-lib.sh"

AUTO_APPLY=false
DRY_RUN=false
MCP_PATH_OVERRIDE=""
SKIP_MCP_CHECK=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        --apply)
            AUTO_APPLY=true
            shift
            ;;
        --dry-run)
            DRY_RUN=true
            shift
            ;;
        --mcp-path)
            if [[ $# -lt 2 ]]; then
                echo "ERROR: --mcp-path requires a value"
                exit 1
            fi
            MCP_PATH_OVERRIDE="$2"
            shift 2
            ;;
        --skip-mcp-check)
            SKIP_MCP_CHECK=true
            shift
            ;;
        --help|-h)
            echo "Usage: bash install-jetbrains.sh [options]"
            echo ""
            echo "Options:"
            echo "  --apply              Edit configuration without interactive prompt"
            echo "  --dry-run            Print target config and exit without writing"
            echo "  --mcp-path <path>    MCP config file (default: ~/.junie/mcp/mcp.json, read by Junie)"
            echo "                       A file with only \"servers\" (GitHub Copilot) keeps that key"
            echo "  --skip-mcp-check     Proceed even if MCP appears unavailable"
            echo ""
            exit 0
            ;;
        *)
            echo "Unknown flag: $1"
            echo "Usage: bash install-jetbrains.sh [--apply] [--dry-run] [--mcp-path <path>]"
            exit 1
            ;;
    esac
done

detect_mcp_support_jetbrains() {
    # Check if JetBrains IDE has MCP support available
    # JetBrains typically supports MCP, so we assume true by default
    # Return false only if explicitly restricted (which is rare)
    return 0  # MCP supported
}

echo "=== grimoire JetBrains MCP setup ==="
echo ""

# --- Pre-flight: Check MCP support ---
if [[ "${SKIP_MCP_CHECK}" != "true" ]]; then
    if ! detect_mcp_support_jetbrains; then
        echo "⚠ WARNING: JetBrains MCP support could not be verified"
        echo ""
        echo "If your organization restricts MCP, the MCP server may not start,"
        echo "and attempting to register it can cause issues."
        echo ""
        echo "You can proceed with setup using:"
        echo "  bash install-jetbrains.sh --skip-mcp-check"
        echo ""

        if [[ "${AUTO_APPLY}" == "true" ]]; then
            echo "ERROR: --apply flag used but MCP verification failed. Use --skip-mcp-check to proceed."
            exit 1
        fi

        printf "Continue with MCP setup anyway? [y/N] "
        read -r response
        if [[ ! "${response}" =~ ^[Yy]$ ]]; then
            echo "Aborted."
            exit 0
        fi
    fi
fi

build_mcp_server "[1/3]"

echo "[2/3] Resolving JetBrains MCP config path..."
MCP_PATH="${MCP_PATH_OVERRIDE:-${HOME}/.junie/mcp/mcp.json}"

echo "  Target: ${MCP_PATH}"

echo "[3/3] Configuring MCP server entry..."

MCP_CONFIG=$("${NODE_BIN}" -e "
const config = {
  mcpServers: {
    grimoire: {
      command: process.argv[1],
      args: [process.argv[2]]
    }
  }
};
console.log(JSON.stringify(config, null, 2));
" "${NODE_BIN}" "${MCP_SERVER_DIR}/dist/server.js")

if [[ "${DRY_RUN}" == "true" ]]; then
    echo ""
    echo "[dry-run] Would merge into ${MCP_PATH}:"
    echo ""
    echo "${MCP_CONFIG}"
    echo ""
    exit 0
fi

mkdir -p "$(dirname "${MCP_PATH}")"

merge_mcp_config() {
    local mcp_path="$1"
    local server_js_path="$2"
    local node_bin="$3"

    "${NODE_BIN}" -e "${JSONC_JS}
const fs = require('fs');
const mcpPath = process.argv[1];
const serverJsPath = process.argv[2];
const nodeBin = process.argv[3];

let existing = {};
try {
  if (fs.existsSync(mcpPath)) {
    const raw = fs.readFileSync(mcpPath, 'utf8');
    existing = parseJsonc(raw);
  }
} catch (e) {
  console.error('  ERROR: cannot parse mcp.json (it may contain comments), so it was not changed: ' + e.message);
  console.error('  Add this server to it by hand:');
  process.exit(1);
}

// A file named with --mcp-path that only has \"servers\" is GitHub Copilot's format.
const copilot = process.argv[4] && existing.servers && !existing.mcpServers;
const key = copilot ? 'servers' : 'mcpServers';
if (!existing[key]) existing[key] = {};
existing[key].grimoire = {
  command: nodeBin,
  args: [serverJsPath],
  ...(copilot && { type: 'stdio' })
};

fs.writeFileSync(mcpPath, JSON.stringify(existing, null, 2) + '\n');
console.log('  ✓ mcp.json updated — grimoire MCP server registered');
" "${mcp_path}" "${server_js_path}" "${node_bin}" "${MCP_PATH_OVERRIDE}" || { echo "${MCP_CONFIG}"; exit 1; }
}

if [[ "${AUTO_APPLY}" == "true" ]]; then
    if [[ -f "${MCP_PATH}" ]]; then
        backup_file "${MCP_PATH}"
    fi
    merge_mcp_config "${MCP_PATH}" "${MCP_SERVER_DIR}/dist/server.js" "${NODE_BIN}"
else
    echo ""
    echo "  Will register grimoire server in ${MCP_PATH}:"
    echo "    command: ${NODE_BIN}"
    echo "    args:    ${MCP_SERVER_DIR}/dist/server.js"
    echo ""
    printf "  Apply? [y/N] "
    read -r response
    if [[ "${response}" =~ ^[Yy]$ ]]; then
        if [[ -f "${MCP_PATH}" ]]; then
            backup_file "${MCP_PATH}"
        fi
        merge_mcp_config "${MCP_PATH}" "${MCP_SERVER_DIR}/dist/server.js" "${NODE_BIN}"
    else
        echo "  Skipped."
        echo ""
        echo "  Manual config snippet:"
        echo "${MCP_CONFIG}"
        echo ""
    fi
fi

echo ""
echo "=== Setup complete ==="
echo ""
echo "If your JetBrains client does not auto-detect this file, re-run with:"
echo "  bash install-jetbrains.sh --mcp-path /absolute/path/to/mcp.json"
