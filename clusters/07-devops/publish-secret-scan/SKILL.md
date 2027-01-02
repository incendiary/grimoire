---
name: publish-secret-scan
description: "Deploys standard secret-scanning infrastructure, a custom gitleaks config and a GitHub Actions secret-scan workflow, to one or more repos in bulk. Use when setting up a new repo for publication, applying security scanning across a batch of repos, or asked to add secret scanning to a repo. Part of publishing; start with publish."
---
# publish-secret-scan

> **Status:** COMPLETE
> **Cluster:** 07-devops
> **Type:** action
> **Source:** PycharmProjects session (pattern detected 16x)

## Description
Deploys standard secret-scanning infrastructure — a `.gitleaks.toml` and a
GitHub Actions workflow — to one or more repos in bulk, through one PR per repo.

Invoke when: setting up a new repo for publication, or applying security scanning
infrastructure across a batch of repos.

## Context needed
- Corporate/client names to scan for locally (e.g. engagement-specific hostnames); these never go into a repo
- Whether repos are archived (requires unarchive/re-archive dance)
- List of target repos

## What to do

### 1. `.gitleaks.toml`
`bootstrap-security.sh` (step 3) writes the config to commit: the gitleaks default rules plus a short allowlist.

A rule for corporate or client names contains those names, so keep it out of every repo.
Copy `gitleaks-config-template.toml` from this skill directory to a local file such as
`~/.config/gitleaks/corporate.toml`, fill in the placeholders there, and scan each repo with
`gitleaks git --redact --config ~/.config/gitleaks/corporate.toml` before publishing.

### 2. Write `.github/workflows/secret-scan.yml`
```yaml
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
```

If the repo already has a CI workflow, add the two steps to its lint job instead: GitHub bills
private repos a full minute per job. If anyone can push to `main` directly, add
`push: branches: [main]`, or those commits go unscanned.

### 3. Open one PR per repo
Show the user the repo list and what will be added, and wait for a yes. Then run:

```bash
bash bootstrap-security.sh <owner/repo> [<owner/repo> ...]
```

It never pushes to a default branch, keeps files a repo already has, and commits with the
GitHub noreply address.

## Gotchas
- Archived repos are unarchived to push the branch and then re-archived; unarchive again to merge the PR
- `useDefault = true` extends gitleaks' built-in ruleset; check it doesn't over-fire on test fixtures

## Suggested scripts
- `bootstrap-security.sh` — accepts a repo list, handles unarchive/re-archive, opens a PR with whichever of the two files is missing
- `gitleaks-config-template.toml`: template for the local, uncommitted config with corporate and client names
