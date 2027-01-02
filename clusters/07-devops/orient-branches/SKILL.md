---
name: orient-branches
description: "Audits all local and remote branches, sorts each into ready, local-only, conflict, open-PR or stale, and routes it to a PR, manual conflict review or pruning. Use when asked to 'clean up my branch state', 'I have branches everywhere', 'land everything that is ready', or for a pre-release branch hygiene pass. For overall repo state use orient."
---
# orient-branches

> **Status:** COMPLETE
> **Cluster:** 07-devops
> **Type:** action

## Description

Audits all local and remote branches in a repository, surfaces what each one contains,
and routes it to the correct resolution: open a PR, push first then PR, flag for manual
conflict resolution, or prune as stale.

The goal is a clean repo state: work lands on `main` via squash PRs; nothing is lost in
local-only branches; conflicts are surfaced for deliberate resolution rather than silently
accumulated.

Invoke when:
- "I have branches everywhere and I don't know what's in them"
- "Clean up my branch state and land everything that's ready"
- Pre-release hygiene pass
- Returning to a repo after a break and finding scattered WIP

---

## Context needed
- Repository root (script auto-detects via `git rev-parse --show-toplevel`)
- GitHub remote named `origin` with `gh` CLI authenticated
- Optional: `--resolve` flag to push and open PRs for every READY and LOCAL-ONLY branch, only once the user has approved them

---

## Execution chain

```
orient-branches        → categorise all branches
        ↓
[READY branches]              → push + gh pr create (if --resolve)
[LOCAL-ONLY branches]         → push first, then PR path
[CONFLICT branches]           → surface diff summary for manual decision
[HAS-PR branches]             → show open PR status + merge readiness
[STALE branches]              → list for pruning decision
[MERGED branches]             → report only (squash-merged already)
        ↓
orient                  → verify final repo truth state post-resolution
```

---

## Branch categories

| Category | Condition | Auto-action (--resolve) |
|----------|-----------|------------------------|
| `READY` | ahead of main, no merge conflicts, no open PR | push unpushed local commits (never forced) + create PR |
| `LOCAL-ONLY` | not pushed to remote | push, then treat as READY |
| `HAS-PR` | open PR exists | show PR status + CI state |
| `CONFLICT` | merge conflict with main detected | surface + stop; needs manual |
| `STALE` | zero commits ahead of main | list for deletion decision |
| `MERGED` | commits ahead, but merging them would change nothing (squash-merged) | report only; never pushed or deleted |

---

## What to do (AI instructions)

When this skill is active, run `branch-surface-resolve.sh` first. Then for each
`CONFLICT` branch in the output:

1. Run `git diff main...<branch> --stat` to understand scope
2. Show which files conflict and their full diff
3. Suggest one of:
   - Cherry-pick individual commits onto a clean branch
   - Rebase interactively to isolate the useful commits
   - Create a new branch with just the specific files changed
4. Do not auto-merge anything with conflicts — present options and wait

For `READY` and `LOCAL-ONLY` branches, report first and stop. Pushing publishes the
work, and on a public repo anyone can read it. List the branches with their commits and
ask which ones to publish. For each branch the user names, run `git push -u origin <branch>`
and `gh pr create --head <branch>`, with the title and body taken from its commit log. Use
`--resolve` only if the user approved every listed branch, because it acts on all of them.

---

## Gotchas

- Never `git push --force` to resolve divergence without user confirmation
- Do not squash a branch into main directly — always via PR
- If a branch name has no clear semantic meaning, show commits before acting
- `main` is the canonical target; check for `master` as fallback. Comparisons use `origin/main`, so a stale local `main` does not matter. An unpushed branch already in local `main` is `STALE`, never pushed; a pushed one is judged against `origin/main` only
- Conflict detection uses `git merge-tree --write-tree` (git 2.38 or later), which never touches the working tree; on older git every branch shows as `CONFLICT`

---
