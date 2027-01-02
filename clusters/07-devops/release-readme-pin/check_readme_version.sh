#!/usr/bin/env bash
# check_readme_version.sh
# Asserts that all README version pins of this repo match the current release version.
# Exits 0 if all pins are correct. Exits 1 and prints mismatches if not.
#
# Designed to run as:
#   - a pre-commit hook (blocks commit on mismatch)
#   - a CI step (fails the build on mismatch)
#   - a standalone check after running pin_readme_version.sh
#
# Usage:
#   ./check_readme_version.sh

set -euo pipefail

echo "=== check-readme-version ==="
echo ""

# ── Detect current version ────────────────────────────────────────────────
VERSION=""
VERSION_SOURCE=""

if [[ -f "VERSION" ]]; then
    VERSION=$(tr -d '[:space:]' < VERSION)
    VERSION_SOURCE="VERSION file"
elif git rev-parse --git-dir &>/dev/null; then
    VERSION=$(git describe --tags --abbrev=0 2>/dev/null || true)
    if [[ -n "$VERSION" ]]; then
        VERSION_SOURCE="git tag"
    fi
fi

if [[ -z "$VERSION" && -f "pyproject.toml" ]]; then
    VERSION=$(python3 -c "
import re
try:
    m = re.search(r'^version\s*=\s*[\"\'](.*?)[\"\']', open('pyproject.toml').read(), re.MULTILINE)
    print(('v' + m.group(1)) if m else '')
except Exception:
    pass
" 2>/dev/null || true)
    if [[ -n "$VERSION" ]]; then
        VERSION_SOURCE="pyproject.toml"
    fi
fi

if [[ -z "$VERSION" ]]; then
    echo "  [ERROR] Could not detect version — cannot check README pins."
    exit 1
fi

[[ "$VERSION" != v* ]] && VERSION="v${VERSION}"
echo "  Expected version : $VERSION  (from $VERSION_SOURCE)"
echo ""

ORIGIN_URL=$(git remote get-url origin 2>/dev/null) || {
    echo "  [ERROR] No origin remote: cannot tell which README lines name this repo."
    exit 1
}
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ── Find README files ─────────────────────────────────────────────────────
READMES=()
while IFS= read -r _line; do READMES+=("$_line"); done < <(find . -name "README*" -not -path "*/.git/*" -not -path "*/node_modules/*" | sort)

FAILED=false

for readme in "${READMES[@]}"; do
    # A stale line is one that pin_readme_version.sh would change
    # shellcheck disable=SC2094  # both ends only read the file
    STALE_LINES=$(python3 "${SCRIPT_DIR}/repin.py" "$VERSION" "$ORIGIN_URL" < "$readme" |
        { diff "$readme" - || true; } | sed -n 's/^< /  /p')

    if [[ -n "$STALE_LINES" ]]; then
        echo "  [FAIL] $readme — stale version pin(s):"
        while IFS= read -r stale_line; do
            [[ -n "$stale_line" ]] && echo "         $stale_line"
        done <<< "$STALE_LINES"
        echo ""
        FAILED=true
    fi
done

if $FAILED; then
    echo "  Fix: run pin_readme_version.sh to update all pins to $VERSION"
    echo ""
    echo "=== check-readme-version FAILED ==="
    exit 1
else
    echo "  [PASS] All README version pins are at $VERSION"
    echo ""
    echo "=== check-readme-version PASSED ==="
fi
