#!/usr/bin/env bash
# bootstrap-security.sh
# Opens a PR adding .gitleaks.toml and .github/workflows/secret-scan.yml to one or more repos.
# Files a repo already has are kept.
# Handles the unarchive/re-archive dance for archived repos automatically.
#
# Usage:
#   ./bootstrap-security.sh <owner/repo> [<owner/repo> ...]
#
# Requires: gh CLI authenticated, git
#
# gitleaks-config-template.toml is for a local config with real names in it, so it is never deployed.

set -euo pipefail

if [[ $# -eq 0 ]]; then
    echo "Usage: $0 <owner/repo> [<owner/repo> ...]"
    exit 1
fi

REPOS=("$@")
BRANCH="chore/secret-scanning"
# The PR's commits are public on a public repo, so never use the global Git email.
NOREPLY=$(gh api user --jq '"\(.id)+\(.login)@users.noreply.github.com"')
WORK_DIR=$(mktemp -d)
UNARCHIVED=""
FAILED=""

rearchive() {
    [[ -n "$UNARCHIVED" ]] || return 0
    echo "  Re-archiving $UNARCHIVED (unarchive it again to merge a PR) ..."
    if ! gh repo archive "$UNARCHIVED" --yes; then
        echo "  ERROR: could not re-archive $UNARCHIVED; archive it by hand" >&2
        FAILED="$FAILED $UNARCHIVED"
    fi
    UNARCHIVED=""
}
trap 'rearchive; rm -rf "$WORK_DIR"' EXIT
trap 'exit 130' INT
trap 'exit 143' HUP TERM

echo "Bootstrap security infrastructure"
echo "Repos: ${REPOS[*]}"
echo "Work dir: $WORK_DIR"
echo ""

# Runs in a subshell, so a failure here stops this repo only.
open_pr() {
    # Clone
    REPO_NAME=$(basename "$REPO")
    CLONE_DIR="${WORK_DIR}/${REPO_NAME}"
    git clone "git@github.com:${REPO}.git" "$CLONE_DIR"
    cd "$CLONE_DIR"

    # Deploy .gitleaks.toml
    if [[ -f .gitleaks.toml ]]; then
        echo "  Keeping existing .gitleaks.toml"
    else
        cat > .gitleaks.toml <<'TOML'
title = "gitleaks config"

[extend]
useDefault = true

[allowlist]
paths = [
  '''.gitleaks\.toml''',
  '''\.git/''',
]
TOML
    fi

    # Deploy secret-scan.yml
    mkdir -p .github/workflows
    if [[ -f .github/workflows/secret-scan.yml ]]; then
        echo "  Keeping existing secret-scan.yml"
    else
        cat > .github/workflows/secret-scan.yml <<'YAML'
name: Secret scan
on: pull_request
jobs:
  gitleaks:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          fetch-depth: 0
      - uses: gitleaks/gitleaks-action@e0c47f4f8be36e29cdc102c57e68cb5cbf0e8d1e # v3.0.0
        env:
          GITHUB_TOKEN: ${{ secrets.GITHUB_TOKEN }}
YAML
    fi

    # Check if there is anything new to commit
    if git diff --cached --quiet && git diff --quiet; then
        # Check untracked
        if [[ -z "$(git status --porcelain)" ]]; then
            echo "  No changes needed — files already present"
            return 0
        fi
    fi

    git checkout -q -b "$BRANCH"
    git add .gitleaks.toml .github/workflows/secret-scan.yml
    git -c user.email="$NOREPLY" commit -m "chore: add secret scanning infrastructure"
    git push -u origin "$BRANCH"
    gh pr create --head "$BRANCH" --title "chore: add secret scanning infrastructure" \
        --body "Adds a Gitleaks config and a secret-scan workflow. Existing files are kept."
}

for REPO in "${REPOS[@]}"; do
    echo "=== $REPO ==="

    # Look before changing anything: an earlier run may still be waiting for its PR to be merged.
    rc=0
    git ls-remote --exit-code "git@github.com:${REPO}.git" "refs/heads/$BRANCH" >/dev/null || rc=$?
    if [[ $rc -eq 0 ]]; then
        echo "  Skipped: branch $BRANCH already exists; merge or open its PR, or delete it, then re-run"
        continue
    fi
    # ls-remote --exit-code returns 2 for "no such branch"; anything else means it could not look.
    if [[ $rc -ne 2 ]] || ! PR_URL=$(gh pr list -R "$REPO" --head "$BRANCH" --state open --json url --jq '.[].url'); then
        echo "  ERROR: could not check $REPO" >&2
        FAILED="$FAILED $REPO"
        continue
    fi
    if [[ -n "$PR_URL" ]]; then
        echo "  Skipped: a PR is already open: $PR_URL"
        continue
    fi

    # Check if archived
    IS_ARCHIVED=$(gh repo view "$REPO" --json isArchived --jq '.isArchived' 2>/dev/null || echo "false")

    # Noted before unarchiving, so an interrupt at any point still re-archives.
    if [[ "$IS_ARCHIVED" == "true" ]]; then
        echo "  Repo is archived — unarchiving ..."
        UNARCHIVED="$REPO"
    fi

    # Not "( ... ) || ...": that would switch set -e off inside the subshell.
    set +e
    (
        set -e
        if [[ "$IS_ARCHIVED" == "true" ]]; then gh repo unarchive "$REPO" --yes; fi
        open_pr
    )
    rc=$?
    set -e
    rearchive

    if [[ $rc -eq 0 ]]; then
        echo "  Done."
    else
        echo "  ERROR: $REPO failed" >&2
        FAILED="$FAILED $REPO"
    fi
    echo ""
done

if [[ -n "$FAILED" ]]; then
    echo "Bootstrap finished with failures:$FAILED" >&2
    exit 1
fi
echo "Bootstrap complete."
