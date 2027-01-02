---
name: release-readme-pin
description: "Pins README install instructions to the latest release tag instead of main or master, with a check script usable as a pre-commit hook or CI gate. Use when cutting a new release, asked to 'pin the version in the README', or when README install instructions reference main, master, or an old tag. Part of releasing; start with release."
---
# release-readme-pin

> **Status:** COMPLETE
> **Cluster:** 07-devops
> **Type:** action

## Description
Keeps README install instructions pinned to the latest tagged release rather than
`main`/`master`. Ensures users clone or pip-install a stable, reproducible version.
Provides a check script that can run as a pre-commit hook or CI step to block commits
that reference a stale version.

Invoke when: cutting a new release, asked to "pin the version in the README", or
whenever README install instructions reference `main`, `master`, or an old tag.

## Context needed
- Whether the project uses a `VERSION` file, git tag, or `pyproject.toml` for its
  canonical version (the script detects all three in order)
- Which README files contain install instructions to update
- Whether to wire the check into pre-commit or CI (or both)

## What to do

### Step 1 — Determine the current release version

```bash
bash pin_readme_version.sh --dry-run
```

This prints the detected version and lists every README line that would change,
without modifying any files.

### Step 2 — Apply the pins

```bash
bash pin_readme_version.sh
```

Updated patterns (all READMEs in the repo), only on lines that name this repo
(`owner/repo`, taken from the `origin` remote), so other projects' versions stay put:
- `git clone -b main` → `git clone -b v1.2.9`
- `git clone -b master` → `git clone -b v1.2.9`
- `@main` → `@v1.2.9`
- `@master` → `@v1.2.9`
- `@v1.2.8` (any older tag) → `@v1.2.9`
- `pip install git+https://...@main` → `@v1.2.9`

### Step 3 — Verify with the check script

```bash
bash check_readme_version.sh
```

Exits 0 if all README version pins match the current version. Exits 1 and prints
a diff if any mismatch is found. Use this as a pre-commit hook or CI gate.

### Step 4 — Wire into pre-commit (optional)

Add to `.pre-commit-config.yaml`:

```yaml
- repo: local
  hooks:
    - id: release-readme-pin
      name: README version pin check
      language: system
      entry: bash clusters/07-devops/release-readme-pin/check_readme_version.sh
      pass_filenames: false
      always_run: true
```

Or for a project not using grimoire directly (copy `repin.py` next to
`check_readme_version.sh`, which runs it):

```yaml
- repo: local
  hooks:
    - id: release-readme-pin
      name: README version pin check
      language: system
      entry: bash check_readme_version.sh
      pass_filenames: false
      always_run: true
```

### Step 5 — Wire into CI (optional)

Add a step to your CI workflow, with `check_readme_version.sh` and `repin.py` both committed:

```yaml
- name: Check README version pins
  run: bash check_readme_version.sh
```

## Release workflow integration

This skill fits naturally after `release`:

1. Merge the release-please PR (creates the tag and GitHub release)
2. `pin_readme_version.sh` rewrites README install instructions to the new tag
3. `check_readme_version.sh` verifies the result
4. Commit the README changes on a branch and open a PR (`docs:` prefix, so no new release is triggered)

## Version detection order

1. `VERSION` file in the repo root (trimmed)
2. `git describe --tags --abbrev=0` (latest tag)
3. `version = "..."` in `pyproject.toml`

If none are found the scripts exit 1 with a clear message.

## Gotchas

- **Only rewrites recognisable patterns.** If your README uses a non-standard install
  format, `pin_readme_version.sh` won't touch it: pass it with `--pattern`.
- **A line must name the repo.** A bare `git checkout v1.0.0` on its own line is neither
  rewritten nor reported. An `origin` remote is required.
- **A checkout must follow its clone directly.** `git clone ... && cd <repo> && git checkout v1.0.0`
  works. With another folder name, or a `git fetch` in between, the ref is neither rewritten nor reported.
- **Commit the README changes.** Running `pin_readme_version.sh` modifies files but
  does not commit. Stage and commit after verifying with `check_readme_version.sh`.
- **Check script should run before `git commit`, not after.** Wire it into pre-commit
  so the commit is blocked until the pins are correct, not discovered in CI after push.
- **Tags must be pushed before running.** `git describe --tags` only sees pushed tags.
  If you're using a local-only tag, push it first or set the `VERSION` file.

## Related skills

- `release` — the release mechanics this skill follows
