#!/usr/bin/env bash
# capture-releases.sh
# Exports all GitHub releases for a repo to releases-backup.json before a history wipe.
#
# Usage:
#   ./capture-releases.sh [owner/repo]
#   If no argument supplied, uses the remote origin of the current repo.
#
# Output:
#   releases-backup.json in the current directory (attached files are not included)
#
# Requires: gh CLI authenticated

set -euo pipefail

REPO="${1:-}"

if [[ -z "$REPO" ]]; then
    REPO=$(gh repo view --json nameWithOwner --jq '.nameWithOwner' 2>/dev/null || true)
fi

if [[ -z "$REPO" ]]; then
    echo "ERROR: Could not determine repo. Pass owner/repo as argument or run from inside a git repo."
    exit 1
fi

echo "Capturing releases for $REPO ..."

# `gh release list --json` has no body field, so read the API directly.
# Write to a temp file first, so a failed call cannot overwrite an earlier backup.
if ! LATEST=$(gh release list --repo "$REPO" --limit 1000 --json tagName,isLatest --jq '.[] | select(.isLatest).tagName') ||
    ! gh api "repos/$REPO/releases" --paginate \
    --jq '.[] | {tagName: .tag_name, name, body, isDraft: .draft, isPrerelease: .prerelease, publishedAt: .published_at}' \
    | jq -s --arg latest "$LATEST" 'map(.isLatest = (.tagName == $latest))' > releases-backup.json.tmp; then
    rm -f releases-backup.json.tmp
    echo "ERROR: could not read releases for $REPO. No backup written."
    exit 1
fi
mv releases-backup.json.tmp releases-backup.json

COUNT=$(jq length releases-backup.json)
echo "Captured $COUNT release(s) to releases-backup.json"

if [[ "$COUNT" -eq 0 ]]; then
    echo "No releases found — nothing to preserve."
    exit 0
fi

echo ""
echo "Release tags captured:"
jq -r '.[] | "  " + .tagName + " — " + .name' releases-backup.json
