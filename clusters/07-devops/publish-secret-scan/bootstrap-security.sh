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
trap 'rm -rf "$WORK_DIR"' EXIT

echo "Bootstrap security infrastructure"
echo "Repos: ${REPOS[*]}"
echo "Work dir: $WORK_DIR"
echo ""

for REPO in "${REPOS[@]}"; do
    echo "=== $REPO ==="

    # Check if archived
    IS_ARCHIVED=$(gh repo view "$REPO" --json isArchived --jq '.isArchived' 2>/dev/null || echo "false")

    if [[ "$IS_ARCHIVED" == "true" ]]; then
        echo "  Repo is archived — unarchiving ..."
        gh repo unarchive "$REPO" --yes
    fi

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
      - uses: actions/checkout@v4
        with:
          fetch-depth: 0
      - uses: gitleaks/gitleaks-action@v2
        env:
          GITHUB_TOKEN: ${{ secrets.GITHUB_TOKEN }}
YAML
    fi

    # Check if there is anything new to commit
    if git diff --cached --quiet && git diff --quiet; then
        # Check untracked
        if [[ -z "$(git status --porcelain)" ]]; then
            echo "  No changes needed — files already present"
            cd "$WORK_DIR"
            if [[ "$IS_ARCHIVED" == "true" ]]; then
                echo "  Re-archiving ..."
                gh repo archive "$REPO" --yes
            fi
            continue
        fi
    fi

    git checkout -q -b "$BRANCH"
    git add .gitleaks.toml .github/workflows/secret-scan.yml
    git -c user.email="$NOREPLY" commit -m "chore: add secret scanning infrastructure"
    git push -u origin "$BRANCH"
    gh pr create --head "$BRANCH" --title "chore: add secret scanning infrastructure" \
        --body "Adds a Gitleaks config and a secret-scan workflow. Existing files are kept."

    cd "$WORK_DIR"

    # Re-archive if it was archived
    if [[ "$IS_ARCHIVED" == "true" ]]; then
        echo "  Re-archiving (unarchive it again to merge the PR) ..."
        gh repo archive "$REPO" --yes
    fi

    echo "  Done."
    echo ""
done

echo "Bootstrap complete."
