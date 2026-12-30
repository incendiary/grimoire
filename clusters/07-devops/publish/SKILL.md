---
name: publish
description: "Takes a private repo public, end to end: probes history for secrets and personal data, decides whether to keep or wipe history, applies the standard licence, checks docs and CI, stops for the owner's yes, then flips visibility, releases, protects main and verifies anonymously. Also audits a repo that is already public. Use when making a private repo public, checking what a public repo exposes, or asked to 'prep', 'publish', 'go live', 'open source this' or 'clean up' a repo before pushing to GitHub. Entry point for going public; history rewrite is publish-history-wipe, secret scanning is publish-secret-scan, README is publish-readme."
---
# publish

> **Status:** complete
> **Cluster:** 07-devops
> **Type:** instructional
> **Merged from:** `precommit-bootstrap`, `publish`, `github-repo-prep`

## Pathway

| Step | Skill | When |
|---|---|---|
| 1 | `publish` steps 0 to 2 | Always: probe, file audit, history decision |
| 2 | `publish-history-wipe` | Step 2 says the history cannot be published |
| 3 | `publish-secret-scan` | The repo has no secret-scan workflow |
| 4 | `publish-readme` | README is missing or a placeholder |
| 5 | `ci-local` | Verify CI locally (`--sync`) |
| 6 | `publish` steps 4 to 7 | Pre-flight, **the gate**, go live, verify |
| 7 | `release` | The repo uses release-please |

## Description
Private to public, in order. Going public cannot be undone: assume anything visible for a
minute has been copied. So every check runs before the gate in step 5, and tagging and
branch protection come after it.

**Three actions each need their own explicit yes from the owner, at the time:** rewriting
history, making the repo public, and deleting an old repo. A yes to one is not a yes to
another, and "prepare this for release" is a yes to none of them.

**Repo already public?** Run it as an audit: see "Already public" below.

## Context needed
- Whether the repo has meaningful commit history worth preserving
- Result of the `gitleaks dir` scan in step 4 on the working tree
- Target audience (portfolio / professional / open-source)
- Primary language(s) — used to select pre-commit hooks

## What to do
Set the variables again in every new shell: agent shells do not keep them between calls.
`<skill-dir>` is the folder holding the skill's scripts.

### 0. Probe
Read-only, and it decides how much of the rest applies. Include PR heads, which a normal
clone does not fetch:

```bash
git fetch origin '+refs/pull/*/head:refs/remotes/pr/*'
bash <skill-dir>/audit_history.sh .   # secrets, commit count, every identity in history and tags

# Personal, employer and engagement strings: tree, then all diffs and commit messages
P='<surname>|<employer>|<email-domain>|<internal-host>|<device-id>|/Users/[a-z]+|/home/[a-z]+'
git grep -nIiE "$P"
git log -p -m --all | grep -niE "$P"

# Every email address in files, diffs and commit messages
{ git grep -hIoiE '[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}'
  git log -p -m --all | grep -aoiE '[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}'; } | sort | uniq -c | sort -rn
```

**Contact address:** where a public file needs a contact email, use only the owner's approved
public address, from their private `CLAUDE.md`. If none is set, use a GitHub issue. **Stop** on
any other personal address in files, commits or tags. Commits always use the GitHub noreply address.

PR and issue text, and Actions logs, also become public with the repo. Skim them for the
same strings if history is being kept.

### 1. File audit
- Run `find . -size +10M` and report files by tier:
  - **>100 MB** — hard block; must be removed or moved to LFS
  - **10–100 MB** — flag for explicit approval; list in a `LARGE_FILES.md` or similar
  - **<10 MB** — fine
- Exclude compiled binaries (`*.exe`, `*.dll`, `*.so`, `*.o`), media (`*.mp4`, `*.mkv`, `*.swf`), and build artefacts

### 2. History decision

| Probe result | Action |
|---|---|
| A secret anywhere in history | **Stop.** Rotate it now, whatever happens next. The owner chooses between a fresh repo and `git filter-repo` |
| Personal, employer or engagement data in history or commit emails | Fresh repo: `publish-history-wipe`. If the commits are worth keeping, a new repo with cleaned history: see "Already public" |
| Strings in the current tree only, never committed before | Fix the tree and keep history |
| Clean, but the history is noise | Optional wipe; the owner decides |
| Clean | Keep history |

A force-push does not remove sensitive data from GitHub. Old commits stay fetchable through
`refs/pull/N/head` if the repo ever had a PR, and by commit SHA or through forks even if it
did not. That is why the sensitive rows go to a fresh repo.

If a personal email was found, stop it recurring before making any new commit:
- Owner, in the browser at https://github.com/settings/emails: turn on "Keep my email
  addresses private" and "Block command line pushes that expose my email". Ask the owner to
  confirm both. `gh api user --jq .email` returning `null` only shows that the profile lists
  no public email.
- Set the noreply identity for this repo only, and again in every new clone, which does not inherit it:
  ```bash
  git config user.email "$(gh api user --jq '"\(.id)+\(.login)@users.noreply.github.com"')"
  ```

> ⚠️ `filter-repo` can miss secrets embedded in commit message bodies. Always run a second `gitleaks` pass after filtering.

### 3. Pre-commit setup
Detect the primary language and write `.pre-commit-config.yaml`:

**Always include:**
```yaml
- repo: https://github.com/gitleaks/gitleaks
  rev: v8.24.3           # check https://github.com/gitleaks/gitleaks/releases
  hooks:
    - id: gitleaks
```

**Python projects** — add `ruff` (lint and format):
```yaml
- repo: https://github.com/astral-sh/ruff-pre-commit
  rev: v0.17.3           # check https://github.com/astral-sh/ruff/releases
  hooks:
    - id: ruff-check
      args: [--fix]
    - id: ruff-format
      types_or: [python, pyi, jupyter]  # the hook also rewrites Markdown code blocks by default
```

**.NET projects** — local hook (requires dotnet SDK):
```yaml
- repo: local
  hooks:
    - id: dotnet-format
      name: dotnet format
      language: system
      entry: dotnet format --verify-no-changes
      pass_filenames: false
```

**Shell scripts** — add `shellcheck`:
```yaml
- repo: https://github.com/shellcheck-py/shellcheck-py
  rev: v0.10.0.1         # check https://github.com/shellcheck-py/shellcheck-py/releases
  hooks:
    - id: shellcheck
```

**C/C++ projects** — add `clang-format`:
```yaml
- repo: https://github.com/pocc/pre-commit-clang-tools
  rev: v1.4.5            # check https://github.com/pocc/pre-commit-clang-tools/releases
  hooks:
    - id: clang-format
      args: [--style=Microsoft]
```

**Terraform projects** — add `terraform_fmt`:
```yaml
- repo: https://github.com/antonbabenko/pre-commit-terraform
  rev: v1.99.4           # check https://github.com/antonbabenko/pre-commit-terraform/releases
  hooks:
    - id: terraform_fmt
    - id: terraform_validate
```

Pin all hook versions explicitly. Do not use `latest`.
Run `pre-commit autoupdate` before publishing to refresh pinned versions.

> ⚠️ Version pins above are current as of 2026-06. Always verify against the upstream
> release page before committing — old pins may have known vulnerabilities.

> ⚠️ Python 2 / Jython repos cannot run modern linters. VBA has no standard linter. Ask before adding hooks to these.

### 4. Pre-flight
All of it passes before the gate, on the exact commit to be published:
- **Secrets:** both scans below are clean, and CI scans full history (`fetch-depth: 0`). They use the default
  rules, because the repo's own `.gitleaks.toml` could load none or allow everything. Check by hand any hit that file allows.
  ```bash
  gitleaks dir . -c <(printf '[extend]\nuseDefault = true\n')
  gitleaks git . -c <(printf '[extend]\nuseDefault = true\n')
  ```
- **Hygiene:** no hardcoded hostnames, IPs or IDs; per-user values come from flags or environment variables.
- **`.gitignore`** covers `*.log`, `.env*`, `*.tar.gz`, `config.local.*`, `proposed-skills/`.
- **Licence:** a `LICENSE` file and a matching README section, per "Licence standard" below.
  If the work was done on an employer's device or time, the owner confirms the IP position. Never decide it for them.
- **README** describes the project and carries the authorised-use, no-warranty disclaimer.
- **CI:** green, no tests silently skipped, tools pinned, matrix covers the lowest and newest supported language version.
- **Hooks:** `pre-commit run --all-files` passes.
- **Open PRs:** merged, closed, or updated onto `main`. If a lint setting changed, update each PR before merging it: two PRs that pass separately can break `main` together.
- **Version** (if releasing): merge the bump first so the published commit carries it. 1.0.0 only if the owner calls it stable, otherwise 0.x.
- **Final audit:** `ponytail:ponytail-audit` on the release commit. Try cuts in a scratch copy; apply none without the owner's say. Skip for a tiny repo audited recently.

#### Licence standard
Default: **PolyForm Noncommercial 1.0.0**. No licence means nobody has a clear right to
reuse the code, so do not leave it out by accident.

1. Look for an existing licence and third-party or forked code (`LICENSE*`, `COPYING`, file
   headers, vendored directories). If there is any, stop and ask: its terms may rule out the default.
2. Copy `LICENSE` and the README "Licence" section from https://github.com/incendiary/grimoire.
   Change the year and URL in the `Required Notice` line, and the README's issue link.
3. For the commercial contact, follow the contact address rule in step 0.
4. Show the owner the choice and get a yes. Copies already released keep the terms they came with.

| Alternative | Choose it when |
|---|---|
| MIT or Apache 2.0 | Anyone may use it commercially; Apache adds patent terms. Good for templates |
| GPL 3.0 | Commercial use is fine, but distributed changes must stay open, or upstream code is GPL |

The default also rules out paid work for a business, including at the owner's own employer. Point that out if
their team will use the tool.

### 5. The gate, then go live
**Stop here.** Show the owner the repo name, commit SHA, pre-flight results, anything
skipped, and the history decision. Ask for an explicit yes to make it public, and wait.
Without one, end the session here.

```bash
R=<owner>/<repo>
gh repo edit "$R" --visibility public --accept-visibility-change-consequences
```

Then, once CI is green on the public repo, release if one is planned. With release-please,
follow `release`. Otherwise this creates the tag and the release together:

```bash
gh release create vX.Y.Z --repo "$R" --target <full-sha> --title vX.Y.Z --notes-file <notes.md>
```

Open any follow-up issues last.

### 6. Repository settings
**Secret scanning and push protection.** Free on public repos, so turn both on straight
after the flip. Two calls, because push protection needs scanning on first:

```bash
gh repo edit "$R" --enable-secret-scanning
gh repo edit "$R" --enable-secret-scanning-push-protection
```

**Branch protection.** Skip it if the owner wants to push directly to `main`, and say so in the report. On a
personal Free plan it only works on public repos (private ones return 403), so it comes
after the flip.

Look first, because the `PUT` below replaces all existing protection:

```bash
gh api "repos/$R/branches/main/protection"
```

**404 "Branch not protected":** create it.

```bash
# Pick the CI jobs from this list; names must match exactly. A matrix adds its values: "test (3.12)".
gh api "repos/$R/commits/main/check-runs" --jq '.check_runs[].name' | sort -u

gh api -X PUT "repos/$R/branches/main/protection" --input - <<'JSON'
{
  "required_status_checks": {"strict": true, "contexts": ["<check>", "<check>"]},
  "enforce_admins": true,
  "required_pull_request_reviews": {"required_approving_review_count": 0},
  "restrictions": null,
  "allow_force_pushes": false,
  "allow_deletions": false
}
JSON
```

`strict` makes a PR catch up with `main` before merging, so open PRs may need
`gh pr update-branch`. Zero approvals suits a solo maintainer; raise it for a team.

**Already protected:** do not use the `PUT`. Change only what is missing, for example:

```bash
gh api -X PATCH "repos/$R/branches/main/protection/required_status_checks" -F strict=true
```

Confirm the result:

```bash
gh api "repos/$R" --jq '.security_and_analysis | .secret_scanning.status, .secret_scanning_push_protection.status'
gh api "repos/$R/branches/main/protection" \
  --jq '{checks: .required_status_checks.contexts, strict: .required_status_checks.strict, admins: .enforce_admins.enabled, force_push: .allow_force_pushes.enabled}'
```

### 7. Verify as a stranger
No token, because that is how everyone else sees it:

```bash
curl -s -o /dev/null -w '%{http_code}\n' "https://api.github.com/repos/$R"      # 200
git -c credential.helper= ls-remote "https://github.com/$R"                     # only expected refs
curl -s "https://api.github.com/repos/$R/releases/latest" | jq -r .tag_name     # vX.Y.Z

D=$(mktemp -d)
git -c credential.helper= clone -q --mirror "https://github.com/$R" "$D"
git -C "${D:?}" log --all --format='%ae%n%ce' | sort -u                             # only noreply addresses
```

If `publish-history-wipe` left an old repo behind, check it returns 404 here. It stays
private until the owner separately agrees to delete it.

If something leaked, make the repo private again, treat the data as disclosed, and rotate.

## Already public
Run steps 0, 1, 4 and 7 read-only on two fresh clones. The mirror includes PR heads and is
for the history checks. The normal clone is for everything that reads files (`git grep`,
`find`, `gitleaks dir`, `pre-commit`), which a mirror does not have:

```bash
R=<owner>/<repo>; W=$(mktemp -d); echo "$W"        # note the path for later calls
git clone --mirror "https://github.com/${R:?}" "${W:?}/mirror.git"
git clone "https://github.com/${R:?}" "${W:?}/tree"
bash <skill-dir>/audit_history.sh "${W:?}/mirror.git"
```

Report first and change nothing. There is no gate left to protect, so the order differs:
1. **Rotate** any secret. It is disclosed, and removing it does not change that.
2. **Stop it recurring:** noreply identity and the account email settings (step 2).
3. **Fix the rest:** licence (step 4 standard), README, disclaimer, CI. Then,
   with the owner's yes, the settings in step 6.
4. **History is the owner's decision.** Put these options, with counts from the audit, and
   wait for an explicit yes. None of them reaches existing clones.

| Option | Removes | Costs |
|---|---|---|
| Accept it | Nothing | Nothing. Fair for a personal address, less so for an employer's or client's |
| Surgical edit | Chosen emails or strings from branches and tags. **Not** from `refs/pull/*`, which only GitHub Support can remove, and may decline to | Every later commit SHA changes and tags move; PRs, issues and stars stay |
| Fresh repo (`publish-history-wipe`) | Everything, once the old repo is private or deleted | PRs, issues, releases and stars |
| New repo, cleaned history | The same, but keeps the edited commits on `main` and the tags. Suits data stuck in `refs/pull/*` when the history is worth keeping | PRs, issues, stars and forks. Releases must be recreated |

For the last option, do steps 1 and 2 of the surgical edit, then `publish-history-wipe` steps 1, 2
and 4A. In 4A, push from `edit.git` with `refs/heads/main:refs/heads/main 'refs/tags/*:refs/tags/*'`
instead of `$NEW`, and expect only those refs when you verify. Do not push `refs/heads/*`: it brings bot branches along.

If the repo uses release-please, it must not run before the releases exist. Put
`gh api -X PUT "repos/$R/actions/permissions" -F enabled=false &&` just before the push, recreate the
releases, then set `enabled=true` with `-f allowed_actions=all`, start CI and check it.

### Surgical edit
**1. Freeze.** Merge or close every open PR and stop all pushes before cloning. The push in
step 3 overwrites anything that lands on GitHub after this clone.

**2. Rehearse on a new mirror.** Nothing here touches GitHub. Put the edit files in `$W`:

```bash
# mailmap.txt:  Name <new@address> <old@address>
# messages.txt: old@address==>new@address      (catches Co-authored-by lines)
# content.txt:  string==>replacement           (optional; changes file contents)
R=<owner>/<repo>; W="<absolute-work-dir>"
git ls-remote "git@github.com:${R:?}.git" > "${W:?}/refs-before.txt"
git clone --mirror "git@github.com:${R:?}.git" "${W:?}/edit.git"
cd "${W:?}/edit.git" || exit 1
git rev-parse 'main^{tree}'
git filter-repo --force --mailmap "$W/mailmap.txt" --replace-message "$W/messages.txt"   # --replace-text "$W/content.txt"
git rev-parse 'main^{tree}'                    # unchanged unless --replace-text was used
bash <skill-dir>/audit_history.sh .
```

**3. Push, after the owner's yes.** Back up releases with `capture-releases.sh` first. Push only
branches and tags, never `--mirror`, because GitHub rejects `refs/pull/*`. The push is skipped if
any ref has moved since the clone: go back to step 1.

If `main` is not protected, run only the `R=` line and the `git ls-remote ... && git push` command. Otherwise run all of
this as one script. It lifts two settings, admin enforcement and the force-push block, then puts
back the saved values even if the push fails. **The protection commands have not been tested
against GitHub**, so watch the output.

```bash
R=<owner>/<repo>; W="<absolute-work-dir>"; : "${R:?}" "${W:?}"
gh api "repos/$R/branches/main/protection" > "$W/protection-before.json" || exit 1
ID=$(gh api graphql -f owner="${R%/*}" -f name="${R#*/}" --jq '.data.repository.ref.branchProtectionRule.id // empty' -f query='
  query($owner:String!,$name:String!){repository(owner:$owner,name:$name){ref(qualifiedName:"refs/heads/main"){branchProtectionRule{id}}}}')
ADMINS=$(jq .enforce_admins.enabled "$W/protection-before.json")
FORCE=$(jq .allow_force_pushes.enabled "$W/protection-before.json")
: "${ID:?}" "${ADMINS:?}" "${FORCE:?}"
SET='mutation($id:ID!,$admins:Boolean!,$force:Boolean!){updateBranchProtectionRule(input:{branchProtectionRuleId:$id,isAdminEnforced:$admins,allowsForcePushes:$force}){clientMutationId}}'

gh api graphql -f query="$SET" -f id="$ID" -F admins=false -F force=true
git ls-remote "git@github.com:$R.git" | diff "$W/refs-before.txt" - &&
  git -C "$W/edit.git" push --force "git@github.com:$R.git" 'refs/heads/*:refs/heads/*' 'refs/tags/*:refs/tags/*'
gh api graphql -f query="$SET" -f id="$ID" -F admins="$ADMINS" -F force="$FORCE"

gh api "repos/$R/branches/main/protection" > "$W/protection-after.json"
diff <(jq -S . "$W/protection-before.json") <(jq -S . "$W/protection-after.json") && echo "protection restored"
```

If the last line does not print `protection restored`, fix the protection by hand before anything else.

Everyone re-clones and sets the noreply identity again (step 2): a merge from an old clone brings the old history back.

To check several repos, repeat per repo and report one table. Never batch the fixes.

## Gotchas
- Author, committer and tagger emails survive content-based wipes; `audit_history.sh` lists all three
- User may have legitimate large files; always confirm before excluding

## Suggested scripts
- `find-large-files.sh` — report files by size tier (>100 MB, 10–100 MB, tracked binaries)
- `audit_history.sh` — gitleaks on full history, counts commits, lists identities, recommends approach
- `detect-language.sh` — infer primary language from file extensions and suggest pre-commit hooks
