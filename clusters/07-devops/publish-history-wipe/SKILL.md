---
name: publish-history-wipe
description: "Publishes a repo without its git history: a fresh repo holding one commit when the old history is sensitive, or a force push over the existing repo when it is only untidy. Scans for sensitive strings, captures releases and tags, and stops for approval. Use when a repo needs clean history before publication and history need not be kept, or when git filter-repo has already been tried and references remain. Part of publishing; start with publish."
---
# publish-history-wipe

> **Status:** COMPLETE
> **Cluster:** 07-devops
> **Type:** action
> **Source:** PycharmProjects session (pattern detected 16x)

## Description
Replaces a repo's history with a single commit whose tree is identical to the release
commit. Two methods:

| Why the history must go | Method |
|---|---|
| It holds personal, employer or engagement data, or a secret | **A. Fresh repo** |
| It is only noise | **B. Force push** |

Method B is not a clean-up. GitHub keeps old commits fetchable through `refs/pull/N/head`
if the repo ever had a PR, open or closed, and by SHA or through forks regardless.

Invoke when: a repo needs a clean history before publication and history preservation
is not required, or when `git filter-repo` has already been attempted and references remain.

## Context needed
- The commit to publish: final, reviewed, and carrying the release version
- Sensitive string patterns to scan for (corporate names, hostnames, credentials)
- Whether the repo has releases, tags, issues, secrets or variables that need recreating

## What to do
Set the variables again in every new shell: agent shells do not keep them between calls.
`<skill-dir>` is the folder holding this skill's scripts.

### 1. Scan and capture
If a secret turns up, stop and have the owner rotate it: a wipe does not un-leak it.
The new commit publishes every file, so apply the contact address rule in `publish` step 0 first.

```bash
R=<owner>/<repo>
git clone "git@github.com:${R:?}.git" && cd <repo>
gitleaks dir . -c <(printf '[extend]\nuseDefault = true\n') && git grep -nIiE '<corp-name>|<internal-hostname>|<personal-email>'

bash <skill-dir>/capture-releases.sh "${R:?}"      # writes releases-backup.json, without attached files
git tag -l > tags-backup.txt
gh repo view "$R" --json description,homepageUrl,repositoryTopics
gh secret list -R "$R"; gh variable list -R "$R"   # secret values cannot be read back
```
Download any release files worth keeping with `gh release download <tag> -R "$R"`: they go when
the old repo is deleted.

### 2. Get approval
Tell the owner which method, and what is lost: commits, and for method A also PRs, issues,
releases, stars, forks, settings and secret values. **Wait for an explicit yes. Never wipe without one.**

### 3. Build the single commit
`commit-tree` reuses the existing tree, so the content cannot drift:

```bash
git config user.name "<public-name>"
git config user.email "<id>+<login>@users.noreply.github.com"
NEW=$(git commit-tree '<sha>^{tree}' -m "Initial commit")
git log -1 --format='%ae %ce' "$NEW"               # both must be the public address
```

### 4A. Fresh repo
If the repo is public, make it private first: renaming it does not hide it. This loses its stars
and detaches its forks, which stay public. Do not go on until the check prints `PRIVATE`:
```bash
gh repo edit "${R:?}" --visibility private --accept-visibility-change-consequences   # only if public
gh repo view "${R:?}" --json visibility --jq .visibility
```
Run this as one command. If the new repo was not created, the old name still redirects to the
old repo, so the push goes ahead only when the repo ID has changed:
```bash
OLD_ID=$(gh api "repos/${R:?}" --jq .id) &&
  gh repo rename <repo>-old -R "$R" --yes &&
  gh repo create "$R" --private --description "<description>" &&
  NEW_ID=$(gh api "repos/$R" --jq .id) && [ "$NEW_ID" != "$OLD_ID" ] &&
  git push "git@github.com:$R.git" "${NEW:?}:refs/heads/main" ||
  echo "STOP: a step failed, or $R is still the old repo"
```
Restore topics, variables and secrets, then **verify while it is still private**:
```bash
git ls-remote "git@github.com:$R.git"              # HEAD and refs/heads/main only
gh api "repos/$R/commits" --paginate --jq '.[].commit | .author.email, .committer.email' | sort -u
gh run list -R "$R" --limit 5                      # CI green on every matrix leg
```
Work from a new clone afterwards: the old one still tracks the old history. The new clone does not
inherit the identity, so repeat both `git config` lines from step 3 in it before committing.

Keep `<repo>-old` private. Until it is deleted, the content can be recovered. **Deleting it
needs a separate, explicit yes**, given after the new repo is verified.

### 4B. Force push
```bash
git push --force origin "${NEW:?}:refs/heads/main"
```
Delete old branches and tags on the remote too, or they keep the old history alive.

### 5. Afterwards
Recreate only the issues and releases still wanted. `recreate-releases.sh` recreates every
captured release, but old tags would all point at the new commit, so delete superseded ones from
`releases-backup.json` first. Push the tags before running it: it refuses a release whose tag is missing.
After a cleaned history, pass filter-repo's map (`edit.git/filter-repo/commit-map`) as the second
argument to keep commit links working. Without it they become plain text, as old PR links always do.
Then return to `publish` step 4.

## Archived repo handling

If the repo is archived, unarchive it before attempting the force push:

```bash
gh repo unarchive incendiary/<repo>
# ... perform wipe and force push ...
gh repo archive incendiary/<repo>
```

The `gh repo unarchive` step requires owner permissions. If the repo is organisation-owned,
check that your token has the `repo` and `admin:org` scopes.

## Gotchas
- GitHub releases are not part of git history: method A loses them. Method B keeps them, but deleting a tag turns its release into a draft
- If the repo has open PRs or branch protection, the force push will fail — resolve first
- Git LFS objects are not copied by the push: run `git lfs push --all <new-remote>` if the repo uses LFS
- Tags without corresponding releases are separate from `gh release list` — run both
  `git tag -l` and `gh release list` before wiping; there is no way to recover them after

## Suggested scripts
- `capture-releases.sh` — dumps all releases to JSON before wipe
- `recreate-releases.sh` — reads JSON and calls `gh release create` for each entry, skipping any that already exist, removing dead links and setting the latest release
