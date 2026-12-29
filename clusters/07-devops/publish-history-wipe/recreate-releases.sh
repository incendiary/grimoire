#!/usr/bin/env bash
# recreate-releases.sh
# Recreates GitHub releases from releases-backup.json after a history wipe.
# Skips any release that already exists, and refuses any whose tag is not on the remote.
# Old PR links become plain text, because the new repo reuses the numbers. Commit links
# follow the commit map if there is one, and otherwise become plain text too.
#
# Usage:
#   ./recreate-releases.sh [owner/repo [commit-map]]
#   commit-map is git filter-repo's filter-repo/commit-map file (cleaned history only).
#   If no argument supplied, uses the remote origin of the current repo.
#
# Prerequisites:
#   - releases-backup.json exists in the current directory (created by capture-releases.sh)
#   - The new repo is already pushed and so are the tags to release
#
# Requires: gh CLI authenticated, jq

set -euo pipefail

REPO="${1:-}"
COMMIT_MAP="${2:-/dev/null}"

if [[ -z "$REPO" ]]; then
    REPO=$(gh repo view --json nameWithOwner --jq '.nameWithOwner' 2>/dev/null || true)
fi

if [[ -z "$REPO" ]]; then
    echo "ERROR: Could not determine repo. Pass owner/repo as argument or run from inside a git repo."
    exit 1
fi

if [[ ! -f releases-backup.json ]]; then
    echo "ERROR: releases-backup.json not found. Run capture-releases.sh first."
    exit 1
fi

COUNT=$(jq length releases-backup.json)
echo "Recreating $COUNT release(s) on $REPO ..."
echo ""

CREATED=0
SKIPPED=0
FAILED=0

# shellcheck disable=SC2016  # jq variables, not shell
REWRITE='
  ($map | split("\n") | map(split(" ") | select(length == 2 and (.[1] | test("^0+$") | not)) | {(.[0]): .[1]}) | add // {}) as $new
  | ("https://github\\.com/" + ($repo | gsub("\\."; "\\."))) as $base
  | "https://github.com/\($repo)/commit/" as $commit
  | .body // ""
  | gsub("\\[(?<text>[^\\]]*)\\]\\(" + $base + "/commit/(?<sha>[0-9a-f]{7,40})\\)";
      if $new[.sha] then "[\($new[.sha][:7])](\($commit)\($new[.sha]))" else .text end)
  | gsub("(?<!\\]\\()" + $base + "/commit/(?<sha>[0-9a-f]{7,40})";
      if $new[.sha] then $commit + $new[.sha] else .sha[:7] end)
  | gsub("\\[(?<text>[^\\]]*)\\]\\(" + $base + "/(issues|pull)/(?<n>[0-9]+)\\)";
      if .text == "#" + .n then "old PR \(.n)" else "\(.text) (old PR \(.n))" end)
  | gsub($base + "/(issues|pull)/(?<n>[0-9]+)"; "old PR \(.n)")
  | gsub("(?<![\\w&/\\[])(PR )?#(?<n>[0-9]+)\\b"; "old PR \(.n)")
'

while IFS= read -r release; do
    TAG=$(echo "$release" | jq -r '.tagName')
    NAME=$(echo "$release" | jq -r '.name')
    BODY=$(echo "$release" | jq -r --arg repo "$REPO" --rawfile map "$COMMIT_MAP" "$REWRITE")
    IS_DRAFT=$(echo "$release" | jq -r '.isDraft')
    IS_PRE=$(echo "$release" | jq -r '.isPrerelease')
    IS_LATEST=$(echo "$release" | jq -r '.isLatest')

    # Check if release already exists
    if gh release view "$TAG" --repo "$REPO" &>/dev/null; then
        echo "  SKIP $TAG — release already exists"
        SKIPPED=$((SKIPPED + 1))
        continue
    fi

    ARGS=(--repo "$REPO" --title "$NAME" --notes "$BODY" --verify-tag "--latest=$IS_LATEST")
    [[ "$IS_DRAFT" == "true" ]] && ARGS+=(--draft)
    [[ "$IS_PRE" == "true" ]] && ARGS+=(--prerelease)

    if gh release create "$TAG" "${ARGS[@]}"; then
        echo "  CREATED $TAG — $NAME"
        CREATED=$((CREATED + 1))
    else
        echo "  FAILED  $TAG: not created (is the tag pushed?)"
        FAILED=$((FAILED + 1))
    fi

done < <(jq -c '.[]' releases-backup.json)

echo ""
echo "Done — created: $CREATED, skipped: $SKIPPED, failed: $FAILED"

WANT=$(jq -r '.[] | select(.isLatest).tagName' releases-backup.json)
LATEST=$(gh release list --repo "$REPO" --limit 1000 --json tagName,isLatest --jq '.[] | select(.isLatest).tagName')
echo "Latest release: ${LATEST:-none} (expected: ${WANT:-none})"
[[ "$FAILED" -eq 0 && "$LATEST" == "$WANT" ]]
