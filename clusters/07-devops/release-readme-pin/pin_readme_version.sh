#!/usr/bin/env bash
# pin_readme_version.sh
# Rewrites README install instructions that name this repo to pin the current release version.
# Replaces references to 'main', 'master', or any older vX.Y.Z tag with the
# current version detected from VERSION file, git tag, or pyproject.toml.
#
# Usage:
#   ./pin_readme_version.sh              # apply changes in-place
#   ./pin_readme_version.sh --dry-run    # show what would change, no edits

set -euo pipefail

DRY_RUN=false
EXTRA_PATTERNS=()

while [[ $# -gt 0 ]]; do
    case "$1" in
    --dry-run)
        DRY_RUN=true
        shift
        ;;
    --pattern)
        [[ $# -ge 2 ]] || { echo "ERROR: --pattern requires a sed expression" >&2; exit 1; }
        EXTRA_PATTERNS+=("$2")
        shift 2
        ;;
    -h | --help)
        cat <<'EOF'
Usage: bash pin_readme_version.sh [--dry-run] [--pattern <sed-expr>]

  --dry-run           Show what would change; do not modify files
  --pattern <expr>    Additional sed expression to apply (can repeat)
                      The placeholder VERSION_TAG is replaced with the
                      detected version before the pattern is applied.
                      Example: --pattern 's|download/main/|download/VERSION_TAG/|g'
EOF
        exit 0
        ;;
    *)
        echo "ERROR: Unknown argument: $1" >&2
        exit 1
        ;;
    esac
done

echo "=== release-readme-pin ==="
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
    echo "  [ERROR] Could not detect version."
    echo "          Provide a VERSION file, a git tag, or version in pyproject.toml."
    exit 1
fi

# Ensure version has a leading 'v'
[[ "$VERSION" != v* ]] && VERSION="v${VERSION}"

echo "  Version  : $VERSION  (from $VERSION_SOURCE)"
$DRY_RUN && echo "  Mode     : DRY RUN — no files will be changed"
echo ""

ORIGIN_URL=$(git remote get-url origin 2>/dev/null) || {
    echo "  [ERROR] No origin remote: cannot tell which README lines name this repo."
    exit 1
}
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ── Find README files ─────────────────────────────────────────────────────
READMES=()
while IFS= read -r _line; do READMES+=("$_line"); done < <(find . -name "README*" -not -path "*/.git/*" -not -path "*/node_modules/*" | sort)

if [[ ${#READMES[@]} -eq 0 ]]; then
    echo "  [WARN] No README files found."
    exit 0
fi

# ── Rewrite ───────────────────────────────────────────────────────────────
# repin.py moves @ref, "-b ref" and "checkout ref" (main, master or vX.Y.Z) to
# the current version, only where they belong to this repo (owner/repo).

CHANGED=0

for readme in "${READMES[@]}"; do
    # Any user-supplied --pattern expressions, with the VERSION_TAG placeholder filled in
    SED_SCRIPT=""
    for extra in "${EXTRA_PATTERNS[@]+"${EXTRA_PATTERNS[@]}"}"; do
        # shellcheck disable=SC2016  # \& is a sed backreference, not a shell expression
        ESC_VER=$(printf '%s\n' "$VERSION" | sed 's/[[\.*^$()+?{|]/\\&/g')
        resolved="${extra//VERSION_TAG/${ESC_VER}}"
        SED_SCRIPT+="${resolved};"
    done

    BEFORE=$(cat "$readme")
    AFTER=$(python3 "${SCRIPT_DIR}/repin.py" "$VERSION" "$ORIGIN_URL" < "$readme" | sed "$SED_SCRIPT")

    if [[ "$BEFORE" != "$AFTER" ]]; then
        CHANGED=$((CHANGED + 1))
        echo "  [CHANGED] $readme"
        diff <(echo "$BEFORE") <(echo "$AFTER") | grep "^[<>]" | while IFS= read -r line; do
            echo "    $line"
        done || true # diff exits 1 when it finds the change
        echo ""
        if ! $DRY_RUN; then
            printf '%s\n' "$AFTER" > "$readme"
        fi
    fi
done

if [[ $CHANGED -eq 0 ]]; then
    echo "  [PASS] All README pins already at $VERSION — nothing to change."
else
    if $DRY_RUN; then
        echo "  $CHANGED README file(s) would be updated (dry run — no changes made)."
        echo "  Run without --dry-run to apply."
    else
        echo "  $CHANGED README file(s) updated."
        echo "  Stage and commit: git add -u && git commit -m \"chore: pin README install refs to $VERSION\""
    fi
fi

echo ""
echo "=== release-readme-pin complete ==="
