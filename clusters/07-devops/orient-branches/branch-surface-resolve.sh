#!/usr/bin/env bash
# branch-surface-resolve.sh
# Audits all local + remote branches, categorises each, and optionally resolves.
#
# Usage:
#   bash branch-surface-resolve.sh              # report only
#   bash branch-surface-resolve.sh --resolve    # report + push + create PRs for READY/LOCAL-ONLY
#   bash branch-surface-resolve.sh --prune-stale # also delete stale branches after confirmation
set -euo pipefail

RESOLVE=false
PRUNE_STALE=false

for arg in "$@"; do
    case "${arg}" in
        --resolve)     RESOLVE=true ;;
        --prune-stale) PRUNE_STALE=true ;;
        --help|-h)
            echo "Usage: bash branch-surface-resolve.sh [--resolve] [--prune-stale]"
            echo ""
            echo "  --resolve      Push and create PRs for READY and LOCAL-ONLY branches"
            echo "  --prune-stale  Delete stale branches (interactive confirmation per branch)"
            echo ""
            exit 0
            ;;
        *)
            echo "Unknown flag: ${arg}"
            exit 1
            ;;
    esac
done

# ─── Helpers ────────────────────────────────────────────────────────────────

ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "${ROOT}"

# Determine main branch name
MAIN_BRANCH="main"
if ! git rev-parse --verify main >/dev/null 2>&1; then
    if git rev-parse --verify master >/dev/null 2>&1; then
        MAIN_BRANCH="master"
    else
        echo "ERROR: Could not find 'main' or 'master' branch."
        exit 1
    fi
fi

if ! command -v gh >/dev/null 2>&1; then
    echo "ERROR: gh CLI not found. Install from https://cli.github.com"
    exit 1
fi

git fetch --all --prune --quiet 2>/dev/null || true

# Compare against the remote main: the local one may be behind, and PRs merge into the remote.
BASE="${MAIN_BRANCH}"
if git rev-parse --verify "origin/${MAIN_BRANCH}" >/dev/null 2>&1; then
    BASE="origin/${MAIN_BRANCH}"
fi

# ─── Collect branches ───────────────────────────────────────────────────────

# All local branches except main/master
LOCAL_BRANCHES=()
while IFS= read -r _line; do LOCAL_BRANCHES+=("$_line"); done < <(
    git branch --format='%(refname:short)' | grep -v "^${MAIN_BRANCH}$" | sort
)

# All remote branches except HEAD/main/master
REMOTE_BRANCHES=()
while IFS= read -r _line; do REMOTE_BRANCHES+=("$_line"); done < <(
    git for-each-ref --format='%(refname)' refs/remotes/origin \
    | sed 's|^refs/remotes/origin/||' \
    | grep -v "^HEAD$" \
    | grep -v "^${MAIN_BRANCH}$" \
    | sort
)

# Union: all unique branch names
ALL_BRANCHES=()
while IFS= read -r _line; do
    [[ -n "${_line}" ]] && ALL_BRANCHES+=("${_line}")
done < <(printf '%s\n' "${LOCAL_BRANCHES[@]+"${LOCAL_BRANCHES[@]}"}" "${REMOTE_BRANCHES[@]+"${REMOTE_BRANCHES[@]}"}" | sort -u)

if [[ ${#ALL_BRANCHES[@]} -eq 0 ]]; then
    echo "No branches found other than ${MAIN_BRANCH}. Repository is clean."
    exit 0
fi

# ─── Categorise ─────────────────────────────────────────────────────────────

declare -a READY=()
declare -a LOCAL_ONLY=()
declare -a HAS_PR=()
declare -a CONFLICT=()
declare -a STALE=()
declare -a MERGED=()

echo "=== orient-branches ==="
echo "Base branch: ${BASE}"
echo "Found ${#ALL_BRANCHES[@]} branch(es) to analyse"
echo ""

for branch in "${ALL_BRANCHES[@]}"; do
    # Does this branch exist locally?
    local_exists=false
    if git rev-parse --verify "${branch}" >/dev/null 2>&1; then
        local_exists=true
    fi

    # Does it exist on remote?
    remote_exists=false
    if git rev-parse --verify "origin/${branch}" >/dev/null 2>&1; then
        remote_exists=true
    fi

    # One ref for the count, the conflict check and the PR text: whichever side holds all the commits.
    diverged=false
    if [[ "${local_exists}" == "false" ]]; then
        ref="origin/${branch}"
    elif [[ "${remote_exists}" == "false" ]]; then
        ref="${branch}"
    elif git merge-base --is-ancestor "${branch}" "origin/${branch}"; then
        ref="origin/${branch}"
    elif [[ $(git rev-list --count "${MAIN_BRANCH}..${branch}") -eq 0 ]]; then
        ref="origin/${branch}"  # the local copy holds nothing that local main lacks: push none of it
    elif git merge-base --is-ancestor "origin/${branch}" "${branch}"; then
        ref="${branch}"
    elif [[ $(git rev-list --count "${BASE}..${branch}") -eq 0 ]]; then
        ref="origin/${branch}"  # the local copy holds nothing that origin's main lacks
    else
        ref="${branch}"
        diverged=true
    fi
    ahead=$(git rev-list --count "${BASE}..${ref}")

    # Local main (which may be unpushed) only counts for a branch with no remote copy: a pushed
    # branch that only local main holds still has a PR to show and a remote copy to keep.
    if [[ "${ahead}" -eq 0 ]] ||
        { [[ "${remote_exists}" == "false" ]] && [[ $(git rev-list --count "${MAIN_BRANCH}..${ref}") -eq 0 ]]; }; then
        STALE+=("${branch}")
        main_ref="${BASE}"
        [[ "${ahead}" -eq 0 ]] || main_ref="local ${MAIN_BRANCH}"
        printf "  [STALE]      %s: 0 commits ahead of %s\n" "${branch}" "${main_ref}"
        continue
    fi

    # Check for open PR
    pr_url=""
    if [[ "${remote_exists}" == "true" ]]; then
        pr_json=$(NO_COLOR=1 GH_PAGER='' gh pr list \
            --head "${branch}" --state open \
            --json number,url,title,statusCheckRollup \
            --limit 1 2>/dev/null || echo "[]")
        if [[ "${pr_json}" != "[]" && "${pr_json}" != "" ]]; then
            pr_url=$(echo "${pr_json}" | grep -o '"url":"[^"]*"' | head -1 | cut -d'"' -f4 || true)
            HAS_PR+=("${branch}|${pr_url}|${ahead}")
            printf "  [HAS-PR]     %s — %d commit(s) — %s\n" "${branch}" "${ahead}" "${pr_url}"
            continue
        fi
    fi

    if [[ "${diverged}" == "true" ]]; then
        CONFLICT+=("${branch}|${ahead}|${ref}")
        printf "  [CONFLICT]   %s — local and origin have DIVERGED\n" "${branch}"
        continue
    fi

    # Merge in memory to detect conflicts: the working tree and any merge in progress stay untouched
    if ! merged_tree=$(git merge-tree --write-tree "${BASE}" "${ref}" 2>/dev/null); then
        CONFLICT+=("${branch}|${ahead}|${ref}")
        printf "  [CONFLICT]   %s — %d commit(s) — MERGE CONFLICT DETECTED\n" "${branch}" "${ahead}"
        continue
    fi

    # A squash merge leaves the commits "ahead", but merging them again would change nothing.
    if [[ "${merged_tree}" == "$(git rev-parse "${BASE}^{tree}")" ]]; then
        MERGED+=("${branch}")
        printf "  [MERGED]     %s: its changes are already in %s\n" "${branch}" "${BASE}"
        continue
    fi

    if [[ "${remote_exists}" == "false" ]]; then
        LOCAL_ONLY+=("${branch}|${ahead}|${ref}")
        printf "  [LOCAL-ONLY] %s — %d commit(s) — not pushed\n" "${branch}" "${ahead}"
    else
        READY+=("${branch}|${ahead}|${ref}")
        unpushed=""
        if [[ "${ref}" == "${branch}" ]]; then
            unpushed=", $(git rev-list --count "origin/${branch}..${branch}") not pushed yet"
        fi
        printf "  [READY]      %s — %d commit(s)%s\n" "${branch}" "${ahead}" "${unpushed}"
    fi
done

echo ""
echo "─── Summary ────────────────────────────────────────────────────────"
printf "  READY:        %d\n" "${#READY[@]}"
printf "  LOCAL-ONLY:   %d\n" "${#LOCAL_ONLY[@]}"
printf "  HAS-PR:       %d\n" "${#HAS_PR[@]}"
printf "  CONFLICT:     %d\n" "${#CONFLICT[@]}"
printf "  STALE:        %d\n" "${#STALE[@]}"
printf "  MERGED:       %d\n" "${#MERGED[@]}"
echo ""

# ─── Surface conflicts ───────────────────────────────────────────────────────

if [[ ${#CONFLICT[@]} -gt 0 ]]; then
    echo "─── CONFLICT branches (manual resolution required) ─────────────────"
    for entry in "${CONFLICT[@]}"; do
        IFS='|' read -r branch ahead ref <<< "${entry}"
        echo ""
        echo "  Branch: ${branch} (${ahead} commit(s))"
        echo "  Commits:"
        git log --oneline "${BASE}..${ref}" | sed 's/^/    /'
        echo "  Files changed:"
        git diff --stat "${BASE}...${ref}" | tail -1 | sed 's/^/    /'
        echo ""
        echo "  Suggested resolution options:"
        echo "    a) Cherry-pick individual commits onto a clean branch"
        echo "    b) Rebase interactively to isolate useful changes"
        echo "    c) Create new branch from main with specific files only"
    done
    echo ""
fi

# ─── Resolve READY and LOCAL-ONLY ───────────────────────────────────────────

if [[ "${RESOLVE}" == "true" ]]; then
    if [[ ${#LOCAL_ONLY[@]} -gt 0 ]]; then
        echo "─── Pushing LOCAL-ONLY branches ────────────────────────────────────"
        for entry in "${LOCAL_ONLY[@]}"; do
            branch="${entry%%|*}"
            echo "  Pushing ${branch}..."
            git push -u origin "${branch}"
            IFS='|' read -r branch ahead ref <<< "${entry}"
            READY+=("${branch}|${ahead}|origin/${branch}")  # already pushed
        done
        echo ""
    fi

    if [[ ${#READY[@]} -gt 0 ]]; then
        echo "─── Creating PRs for READY branches ────────────────────────────────"
        for entry in "${READY[@]}"; do
            IFS='|' read -r branch ahead ref <<< "${entry}"

            echo ""
            echo "  Branch: ${branch} (${ahead} commit(s))"

            # The PR is built from origin, so local commits go up first (never forced).
            if [[ "${ref}" == "${branch}" ]] && ! git push origin "${branch}"; then
                echo "  WARNING: push failed for ${branch}; no PR created"
                continue
            fi

            # Build PR title from last commit subject
            pr_title=$(git log --format="%s" "${BASE}..${ref}" | head -1)

            # Build PR body from all commit subjects
            pr_body=$(git log --format="- %s" "${BASE}..${ref}")

            NO_COLOR=1 GH_PAGER='' gh pr create \
                --base "${MAIN_BRANCH}" \
                --head "${branch}" \
                --title "${pr_title}" \
                --body "${pr_body}" \
                2>&1 || echo "  WARNING: PR creation failed for ${branch} (may already exist)"
        done
        echo ""
    fi
else
    if [[ ${#READY[@]} -gt 0 || ${#LOCAL_ONLY[@]} -gt 0 ]]; then
        echo "─── Next steps for READY / LOCAL-ONLY ──────────────────────────────"
        echo "  Re-run with --resolve to push and create PRs for ALL of these branches."
        echo ""
    fi
fi

# ─── Stale prune ─────────────────────────────────────────────────────────────

if [[ "${PRUNE_STALE}" == "true" && ${#STALE[@]} -gt 0 ]]; then
    echo "─── Pruning STALE branches ─────────────────────────────────────────"
    for branch in "${STALE[@]}"; do
        printf "  Delete %s? [y/N] " "${branch}"
        read -r answer
        if [[ "${answer}" =~ ^[Yy]$ ]]; then
            if git branch -d "${branch}" 2>/dev/null; then
                echo "  Deleted local: ${branch}"
            fi
            # The lease refuses if the remote branch has moved since the fetch above
            if git push --force-with-lease="${branch}:origin/${branch}" origin --delete "${branch}" 2>/dev/null; then
                echo "  Deleted remote: ${branch}"
            fi
        fi
    done
    echo ""
fi

echo "─── Done ───────────────────────────────────────────────────────────"
if [[ ${#CONFLICT[@]} -gt 0 ]]; then
    echo "  ACTION REQUIRED: ${#CONFLICT[@]} branch(es) with conflicts need manual resolution."
fi
if [[ "${RESOLVE}" == "false" && $((${#READY[@]} + ${#LOCAL_ONLY[@]})) -gt 0 ]]; then
    echo "  Run with --resolve to auto-push and PR the READY/LOCAL-ONLY branches."
fi
