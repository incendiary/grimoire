# Changelog

All notable changes to this project will be documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.0.0/).
This project uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

---

## [Unreleased]

Release automation migrated to `release-please`; retired the manual VERSION-bump/tag
workflow.

### Removed

- `docker-publish.sh` and `docker-test.sh` (replaced by a GitHub Actions example in `release-docker-ghcr`), `check-provider-compat.sh` (use `terraform init` and `terraform providers`), `scripts/release-backfill.sh`, and the MCP server's log rotation.
- Per-skill `README.md` files (3,131 lines duplicating `SKILL.md`), cluster READMEs, `docs/skill-readme-template.md`, the roadmap collection tooling (`roadmap-collect.sh`, `check-roadmap-sync.sh`, its pre-commit hook and CI step), finished discoverability task briefs, and speculative roadmap items in `SKILL.md` files. `ROADMAP.md` now lists open work directly; `SKILLS.md` is the index.
- `orient-authored-repos` (replaced by a `gh repo list --source` line in global CLAUDE.md), `grimoire-find`, `plan-environment`, `ci-tests`; `review-ios-signing` moved to `archive/`; empty `04-security` cluster.
- `PROJECT-WORKFLOWS.md` (replaced by the pathway tables and a short README summary).
- `npm-lockfile-integrity`, `python-lockfile-integrity` and `npm-provenance-attestation` (replaced by `deps-integrity`).

### Changed

- `publish`, `publish-readme` and `publish-history-wipe` list every email address before publication, and allow only the owner's approved public contact address.
- Python formatting standard is now `ruff format` with one pinned Ruff, replacing Black, in `ci-standards`,
  `ci-python`, `py-lint` and `publish` templates (Markdown excluded). `lint-gate.sh` still uses Black in repos that
  configure it, and replaces the near-identical `check-ci-ready.sh`. The `py-lint` and `publish` pre-commit templates no longer run both formatters.

### Fixed

- `release-readme-pin`: pinning changed nothing on macOS yet reported success. It now edits only lines that name the repo.
- `roadmap-sync`: one shared word no longer matches an item, `--apply` needs item numbers, and it reads `ROADMAP.md` by default.
- `orient-branches`: compares with `origin/main`, reports squash-merged branches as `MERGED`, and pushes a local-only branch once.
- `deps-integrity`: npm workspaces no longer fail the lockfile check, and hashes other than SHA-512 no longer pass it.
- `grimoire-extract`: one unreadable session no longer loses the rest, and existing stubs are not overwritten.
- `install-jetbrains.sh` writes Junie's `~/.junie/mcp/mcp.json` with the `mcpServers` key. It no longer picks other paths.
- VS Code prompt file locations are written as an object, and an array from an earlier run is converted.
- Trailing-comma handling no longer edits text inside strings, and the uninstaller reports a file it cannot read.
- The installer reads `chat.mcp.access`; `--dry-run` builds nothing; a relative `--mcp-path` is relative to your directory.
- `install-all.sh` keeps a private skill that reuses a retired name; `uninstall-all.sh` no longer fails on bash 5 with nothing to remove.
- MCP server: one unreadable `SKILL.md` drops only that tool and health reports `degraded`; tools require an absolute `workingDirectory`; an uncaught exception ends the process; `zod` is declared.
- `orient`: the README listing command could run shell commands hidden in a file name in a cloned repo.
- `grimoire-extract` uses the `opus` alias, because Claude Opus 4.5 is due to be retired on 22 January 2027.
- Scripts pass ShellCheck 0.12.0. Eight scripts piped into `grep -q` under `pipefail`, so a match could occasionally be read as a failure; they now use here-strings. `install-all.sh` uses the portable `cp -R`.
- `.gitleaks.toml` loaded no detection rules, so the pre-commit hook and CI scan passed whatever was committed. It now extends the default rules.
- `publish`: `audit_history.sh` exited silently on repos with a long history (SIGPIPE from `head` under `pipefail`). It now shows redacted findings, tells a gitleaks failure from a leak, and explains an empty repo.
- `publish-history-wipe`: `capture-releases.sh` asked `gh release list` for a `body` field it does not have, so it failed before every wipe; it now reads the releases API, and a failed call no longer overwrites an earlier backup. The documented commit command combined `-m` and `-c`, which git rejects.
- `publish`: secret scans now always use the default gitleaks rules, so a repo's own `.gitleaks.toml` can no longer make the audit report CLEAN by loading no rules or allowing everything. The noreply identity is set again in every new clone. The "new repo, cleaned history" option pushes only `main` and tags, and keeps Actions off until the releases exist when the repo uses release-please.
- `publish-history-wipe`: the first push goes ahead only when the repo ID has changed, because a failed creation left the old name redirecting to the old repo. `recreate-releases.sh` turns dead PR and commit links into plain text (or remaps commits with a filter-repo map), refuses a release whose tag is missing, and sets and checks the latest release, which `capture-releases.sh` now records.
- `ci-local` auto-fix now runs the failed step's own Black, `ruff check` or `ruff format` command in write mode, with the
  same paths and working directory. Previously a `ruff format --check` failure ran `ruff check --fix`, a step running
  both tools fixed only one, and any failed step mentioning "trufflehog" ran `ruff check --fix .` on the repo. `--sync`
  no longer enables fixes for a tool CI does not pin. Steps that are not a plain list of commands are report-only.
- `ci-local` runs steps with `bash -e`, as GitHub does, so an early failure in a multi-command step is no longer missed
  by the pre-push gate. `--lint` no longer picks up jobs named `trufflehog`.
- `ci-local --gate` (the pre-push hook) now blocks when an auto-fix changed files, names them, and asks you to commit and
  push again. Previously the push went ahead with the unformatted commit.
- `ci-local` never runs a step that calls `gh` or `git push`. Only `gh release` was skipped before, so a local run or the
  pre-push hook could open or comment on issues in the real repo.
- `ci-local` lists and counts `uses:` steps and reusable workflows as CI-only and unverified, except `actions/checkout`
  and `setup-*`. Previously they were left out of the report. A missing PyYAML now prints the virtual environment command.
- Seven scripts in `py-lint`, `tf-guardrails`, `release-readme-pin`, `deps-integrity` and `orient-branches` used bash 4 builtins and failed on macOS's bash 3.2; rewritten, with a CI gate against `mapfile`, `readarray` and `declare -A`. `release-readme-pin` scripts now skip `node_modules`.
- `check-roadmap-sync.sh --check` no longer fails every PR opened on a later day than the last ROADMAP regeneration (it compared the Last updated stamp against today).
- RA-19 and RA-20 briefs: Dependabot already exists; RA-20 pins whatever versions are current.
- `ci-local`: only exit code 127 counts as a missing tool, so a failing step that prints "command not found" now
  blocks, as does a missing repo script.
- `ci-local`: the pre-commit hook is report-only, so it can no longer hide a bad commit from the pre-push gate.
  Reinstall existing hooks with `--install-hook pre-commit` to pick this up.
- `ci-local`: workflow steps can no longer rewrite the real global Git config.
- `ci-local`: steps with `env:`, `GITHUB_*` or an unsupported `shell:` are skipped as unverified; `shell: bash` uses
  `pipefail`; `continue-on-error` is honoured.
- `ci-local`: hooks install correctly from a relative path and in linked worktrees; with `core.hooksPath` set,
  installing fails. A failed install keeps the original hook.
- `ci-local`: conflicting version pins count as unpinned; `--no-hook` overrides `--install-hook`.
- `ci-local`: steps run with `CI=true` and no input; a failed `--sync` and the JavaScript fixer no longer change later steps.
- CI rejects bash 4 case conversion and an unreadable `registry.json`.
- `review-skill` checks for commands that run on load, frontmatter hooks and `allowed-tools`, and records the commit it reviewed.
- `plan-decompose` writes nothing before approval and gives worktree agents paths they can read; `plan-model-tier` asks about destructive work first.
- `roadmap-plan`: the checker now reports an empty field before a bulleted label, and ignores headings inside code fences.
- `deps-integrity` recommends `uv sync --locked`, corrects when pip checks hashes, and reads provenance from the attestation itself.
- Workflow templates pin actions to commit SHAs on current releases, and the `global.json` example uses a full SDK version.
- `orient`, `release-readme-pin`, `tf-guardrails`, `review-codebase` and `ci-standards`: removed an invalid `gh` field, fixed the pre-commit hook language, and corrected steps that other skills or scripts do not support.
- Removed references to the retired session-end hook, a missing script, and an API key path that `grimoire-extract` does not have.

### Added

- `LICENSE`: PolyForm Noncommercial 1.0.0, now the default in the licence standard in `publish`.
- `publish` now covers the whole private-to-public path: a read-only probe, a history decision, pre-flight checks, a hard stop for the owner's yes, go-live, secret scanning, push protection, branch protection, and anonymous verification. It also audits repos that are already public, with a surgical history edit, or a new repo holding the cleaned history, as alternatives to a wipe. `audit_history.sh` lists every author, committer and tagger identity.
- `publish-history-wipe`: fresh-repo method for sensitive history, because a force push leaves old commits fetchable on GitHub.
- `roadmap-plan`: writes a `ROADMAP.md` from a review or audit to a nine-field item standard
  (tier, dependencies, files, context, steps, verify with a negative check, do-not, done-when,
  PR title) so cheaper agents can execute items cold; `check-items.py` enforces completeness.
- `ci-local` auto-fixes prettier and eslint failures when CI runs `npm ci` and the local
  `node_modules` version matches `package-lock.json`, by re-running the step's command in
  write mode (also through a one-line `npm run <script>`).
- `plan-decompose`: code tasks are chunked on symbol boundaries (Serena `get_symbols_overview`),
  with cross-chunk callers found by `find_referencing_symbols`.
- `ci-standards`: `check-clone-refs.sh` now fails when a workflow `uses:` line is not
  pinned to a 40-character commit SHA (local and `docker://` actions exempt).
- `ci-local` detects CI tool pins from `-c` constraints files, `poetry.lock` (`poetry install`), `uv.lock` (`uv sync`), and exact `==` pins in `pyproject.toml`, so auto-fix and `--sync` work in Poetry and uv projects.
- `docs/ponytail-review-2026-10-16.md`: post-programme debt ledger (clean) and audit; RA-23 interim usage snapshot.
- `plan-decompose`: "Dispatching to agents" section (brief fields, model tier, worktrees, verify-not-trust, escalation, serial integration), generalised from the discoverability programme.
- `orient/toolchain-check.sh`: read-only check for bash 4 builtins, Node vs `engines`/`.nvmrc`, PyYAML for `ci-local`, and broken pyenv shims.
- `deps-integrity`: "Accepted advisories" register with template and rules.
- Pathway tables in the `orient`, `plan`, `release` and `publish` entry skills.
- `ci-standards` skill: merges `devops-practices` and `devops-practices-updater` (updater is now the "Evolving this standard" section); check scripts moved to `clusters/07-devops/ci-standards/`.
- `deps-integrity` skill (RA-10): merges lockfile and provenance checks. MCP registry shape: one `deps-integrity` entry, because `executor.ts` runs every bash block in the `SKILL.md` and cannot select a script per entry.
- YAML frontmatter (name, description) on every SKILL.md, so Claude Code can select skills by intent.
- `scripts/gen-catalogue.sh` generates SKILLS.md; README links to it instead of a hand-kept index.
- RA-28 brief: post-programme ponytail-debt ledger and ponytail-audit re-run.
- RA-29 brief: MCP tools to run one registered script instead of every SKILL.md bash block.
- `scripts/check-frontmatter.sh`: validates SKILL.md frontmatter.
- `docs/discoverability-intents.md`: manual routing spot-check.
- `REVIEW.md` and `docs/tasks/discoverability/`: holistic review plus 26 agent-executable
  task briefs and a runbook; tracked in `ROADMAP.md`.
- `release-please-config.json` + `.release-please-manifest.json` — `release-type: simple`
  targeting the root `VERSION` file, `skip-changelog: true` (this file stays
  hand-written).
- `.github/workflows/release-please.yml` — maintains a standing release PR from
  conventional-commit messages on `main`; merging it bumps `VERSION`, tags, and creates
  the GitHub Release atomically. Authenticated via the `RELEASE_PLEASE_TOKEN` repo
  secret (fine-grained PAT), not the default `GITHUB_TOKEN`, so the release PR still
  triggers `pull_request`-scoped CI under branch protection.
- `scripts/usage-report.py`: skill usage from Claude Code transcripts and MCP logs.

### Changed

- `release` rewritten around release-please (merge the standing release PR, or set release-please up); `release.sh` removed. `ci-standards` states release-please as the versioning default.
- `orient-morning-run` is report-only by default; `--merge` merges passing Dependabot PRs. `--all` now lists only non-fork, non-archived repos, and counters no longer exit under `set -e` on bash 4.1+.
- Removed the unsourced "2-3x quality per invocation" claim from `plan-verify`.
- Merged `write-tone`, `write-human`, `write-exec` into `write` (three modes); `plan-handoff` into `plan-decompose` (mid-task handoff section); `roadmap-deliver` into `roadmap` (versions from release-please, no protection bypass). 41 to 32 skills.
- `session-skill-extractor` renamed `grimoire-extract` and made on-demand only: Stop hook and `install.sh` removed, stub bar raised to 3 occurrences, and `generate_stubs.py` refuses to write past 20 queued stubs (`REVIEW DUE`), prompting a review with the owner.
- `roadmap-sync` no longer adds planned items; it ticks and removes only.
- `docs/skill-review-2026-10.md`: review of every skill; work items SR-1 to SR-7 in `ROADMAP.md`.
- Skills renamed to pathway prefixes (`orient-`, `plan-`, `release-`, `publish-`, `ci-`, `write-`, `incident-`, `review-`, `grimoire-`, `roadmap-`); 31 renames, full mapping in `scripts/renamed-skills.txt`. `install-all.sh --update` now removes and backs up installed copies under old names; `uninstall-all.sh` treats old names as managed.
- build.sh and the MCP server now read descriptions from SKILL.md frontmatter; registry.json no longer carries descriptions.
- **Breaking:** `local-ci` is now `ci-local` and absorbs `pre-push-validation` (new `--strict` and `--no-hook` flags; script still `local-ci.sh`). Remove any old `pre-push-validation` hook before installing `ci-local`'s pre-push hook.

### Removed

- `pre-push-validation` skill (merged into `ci-local`).
- "Test on real X" validation items from skill roadmaps (40 items).
- `.github/workflows/release-on-tag.yml` — superseded by `release-please-action`, which
  now owns tag + release creation directly.
- test-before-asking, mid-task-checkin, pre-commit-aware-commits, cwd-verification, verify-code-version (duplicated Claude Code behaviour or belong in global CLAUDE.md).
- Unused scripts: model-select.sh, scripts/roadmap-close.sh, scripts/skill-dependency-graph.sh.
- VERSION/tag drift checks from this repo's CI (release-please keeps them in step).
- Per-skill README Installation sections and the readme-quality CI job (installation is documented once in README.md).
- python-lint-gate, format-before-commit, python-ci-lint-precheck and python-black-ruff-authoring, merged into `py-lint` (RA-09).

### Changed

- terraform-aws-syntax, terraform-checkov-skips and terraform-version-compat merged into tf-guardrails.
- roadmap-driver renamed to roadmap; grimoire-roadmap-status removed (use scripts/roadmap-collect.sh).

- repo-compass renamed to orient; git-push-protocol-handler folded into it.
- `CLAUDE.md`: "Delivery loop" no longer includes manual `VERSION` bump or
  `git tag`/`gh release create` steps; added a "Releases" section documenting the new
  flow. Removed the now-obsolete "VERSION conflict resolution (squash merges)" section
  — feature branches never touch `VERSION`, so it can no longer conflict.
- install-vscode.sh, install-jetbrains.sh and uninstall-vscode.sh share scripts/install-lib.sh.

### Security

- MCP tools run one registered script via `execFile` (no shell) instead of every bash block in `SKILL.md`. Tools whose scripts push, merge, or delete (`orient-branches`, `orient-morning-run`, `publish-history-wipe`, `publish-secret-scan`, `release`) and `publish-readme` (no script) are no longer exposed over MCP; `deps-integrity` is split into `-npm`, `-python`, and `-provenance` tools. Pre-commit TruffleHog aligned with CI (v3.99.0).
- GitHub Actions pinned to commit SHAs; TruffleHog pre-commit aligned with CI (v3.98.0).
- mcp-server: @modelcontextprotocol/sdk 1.29.0 to 1.32.1 and npm audit fix for transitive advisories.

---

## [1.7.1] — 2026-09-28

`ROADMAP.md` drift-prevention: a new automated check keeps it in sync with the
per-skill README `## Roadmap` sections going forward.

### Added

- `clusters/07-devops/devops-practices/check-roadmap-sync.sh` — diffs
  `ROADMAP.md`'s generated block (delimited by `<!-- ROADMAP-COLLECT:START/END -->`)
  against `scripts/roadmap-collect.sh`'s output. `--check` (gate, exit 1 on drift) /
  `--fix` (regenerate in place). Grimoire-repo-specific, not portable like the other
  three `check-*.sh` scripts.
- Wired as a 4th step in `devops-check.yml` and as a local `pre-commit` auto-fix
  hook (`.pre-commit-config.yaml`, triggered on any `clusters/*/*/README.md` change).

### Fixed

- `devops-check.yml`: its check steps lacked `continue-on-error: true`, so a
  version-sync failure (expected on every version-bump PR) was silently skipping
  clone-ref-pinning and test-baseline checks entirely for the rest of the job.
  Added `continue-on-error: true` to all four steps plus a final "Fail if any
  check failed" step, so every check now actually runs while the job's overall
  pass/fail stays accurate.

---

## [1.7.0] — 2026-09-28

Offensive-security content extracted to its own private submodule.

### Added


### Changed

- `install-all.sh`, `uninstall-all.sh`, `build.sh`: discover any mounted
  `clusters-*/clusters` submodule instead of hardcoding `clusters-private/`
- `scripts/roadmap-close.sh`, `scripts/skill-dependency-graph.sh`,
  `clusters/01-meta/skill-keyword-lookup/find-skill.sh`: same generalisation
- `validate.yml`: shellcheck exclusion generalised from `clusters-private/*` to
  `clusters-*/*`
- `VERSION`: 1.6.36 → 1.7.0

---

## [1.6.15] — 2026-06-18

Install scripts resolve full Node.js path at install time.

### Fixed
- `install-jetbrains.sh` + `install-vscode.sh`: resolve absolute path to node >=22
  at install time and write it into mcp.json instead of bare `node`. Fixes silent
  failures when JetBrains or VS Code launch without the user's shell PATH (nvm
  aliases are not inherited by GUI apps). Search order: PATH → Homebrew
  (`/opt/homebrew/bin/node`) → nvm versions descending → Volta. Prepends resolved
  node's directory to PATH when invoking npm so npm itself uses the correct node.

### Added
- ROADMAP.md: new item tracking the fix (now ticked)

---

## [1.6.14] — 2026-06-18

Meta session skills worked examples; security log retention reference; DevOps skip
patterns and provider version matrix.

### Added
- `01-meta/mid-task-checkin` — worked example: 10-step comms-cluster refactor session
  with two check-in points (post-content and pre-merge), showing what the pause
  prevented
- `01-meta/test-before-asking` — concrete ask vs test examples grouped by session type
  (Python/dependency, shell/file, refactor/code editing) plus a table of decisions
  that still require asking
- `03-incident/incident-ask-builder` — two worked examples: iOS signing compromise (P1)
  and AWS credential compromise (P2), showing full evidence ask output grouped by owner
  with urgency tiers and retention risk flags
- `04-security/ios-signing-risk` — Apple Developer Portal log retention window table
  (Activity, App Store Connect, TestFlight, ABM Audit, APNS, HSM); immediate-collection
  targets checklist; what Apple does not provide
- `07-devops/pre-commit-aware-commits` — gitleaks false-positive allowlist template for
  `.gitleaks.toml` (path-scoped, commit SHA, stopword, regex allow types); inline
  suppression pattern; guidance against `--no-verify`
- `07-devops/terraform-checkov-skips` — common skip patterns with justifications for S3,
  EC2/launch template, IAM, security groups, RDS, Lambda, CloudTrail
- `07-devops/terraform-aws-syntax` — provider version matrix for known argument-type
  changes (S3 v4 resource split, db_instance password v5, EKS network config, etc.);
  lock file version constraint tip

---

## [1.6.13] — 2026-06-18


### Added

---

## [1.6.12] — 2026-06-18

PE binary analysis reference additions and API hashing end-to-end example.

### Added

---

## [1.6.11] — 2026-06-18

README lag ticks for installed skills.

### Changed
- `01-meta/karpathy-environment`, `karpathy-framework`, `karpathy-spec`, `karpathy-verify`
  — tick Ship roadmap items (all four installed via `install-all.sh --update`)
- `07-devops/python-lockfile-integrity` — tick Ship roadmap item (installed)

---

## [1.6.10] — 2026-06-18


### Added

---

## [1.6.9] — 2026-06-18

DevOps GHA snippets, multi-arch Docker support, script enhancements.

### Added
- `07-devops/npm-lockfile-integrity` — CI workflow snippet (`npm ci` + audit + drift check)
- `07-devops/npm-provenance-attestation` — CI workflow snippet (`npm audit signatures` + critical package provenance check)
- `07-devops/docker-ghcr-publish` — multi-arch buildx guide (`linux/amd64,linux/arm64`) and
  GHA workflow for automated GHCR publish on tag push
- `07-devops/git-push-protocol-handler` — SSH agent start/add sequence with diagnosis table
- `07-devops/portfolio-readme-generator` — per-language README skeletons (Python CLI, C# Windows tool, C++ BOF)
- `07-devops/python-lint-gate` — `--staged` flag for staged-files-only mode; pytest F401
  conftest handling notes (`per-file-ignores` and `# noqa: F401` patterns)
- `07-devops/readme-version-pin` — `--pattern` flag on `pin_readme_version.sh` for
  custom install line formats; `VERSION_TAG` placeholder substitution

---

## [1.6.8] — 2026-06-18

Add worked examples to 01-meta and 05-technical skills.

### Added
- `01-meta/task-decomposer` — worked example: comms cluster decomposed into 3 chunks
  with run-book, per-chunk scope, verifiable done criteria, and reasoning notes
- `01-meta/task-handoff` — worked example: mid-session handoff document from a real
  grimoire documentation task, including decisions made, remaining work, and fresh-session
  load prompt
- `05-technical/python-black-ruff-authoring` — before/after examples for F401 (unused
  import), F841 (unused variable), E722 (bare except), and B904 (raise without from)

---

## [1.6.7] — 2026-06-18

Add worked examples to the 02-comms cluster skills.

### Added
- `02-comms/executive-translate` — 3 worked examples: finding → CISO brief,
  incident → board summary, risk → C-suite ask; covers CISO, C-suite, and board tiers
- `02-comms/human-rewrite` — before/after pair for each of the 9 style rules
- `02-comms/tone-check` — PASS, FLAG, and borderline example for each of the 4 axes
  (blame, authority, vagueness, softness) with full annotation block output

---

## [1.6.6] — 2026-06-16

Project workflow guide, two new Python skills, and changelog tidy for recent release lineage.

### Added

- `PROJECT-WORKFLOWS.md` — practical skill-stack playbooks for common project types
  (Node.js, Python, .NET, Terraform, security tooling, multi-repo operations)
- `README.md` — Project Workflows section linking to the new guide
- `05-technical/python-black-ruff-authoring` — authoring guide for writing Python
  that passes Black and Ruff first pass; covers common violation patterns (F401, F841, E722, B904)
- `07-devops/python-lint-gate` — unified Ruff + Black gate script with `--check`
  and `--fix` modes; registered as MCP action tool

### Changed

- `CHANGELOG.md` — backfilled release notes for v1.6.2 through v1.6.5
- `ROADMAP.md` — marked post-merge changelog tidy task complete in the
  infrastructure checklist

---

## [1.6.5] — 2026-06-16

Add `branch-surface-resolve` skill for surfacing and resolving scattered branches.

### Added

- `07-devops/branch-surface-resolve` — audit local/remote branches, categorize by state
  (READY/LOCAL-ONLY/HAS-PR/CONFLICT/STALE), optionally resolve via PR creation.
  Includes `--resolve` and `--prune-stale` modes for branch cleanup workflows.
- `clusters/07-devops/README.md` — Workflow 8 section documenting the full
  "Surface and resolve scattered branches" flow
- `mcp-server/registry.json` — registered `branch-surface-resolve` as action tool

---

## [1.6.4] — 2026-06-16

Add `devops-practices` and `devops-practices-updater` skills for grimoire maintenance.

### Added

- `07-devops/devops-practices` — enforcement suite for devops standards:
  version file sync, clone refs, test baseline, README quality gates
- `07-devops/devops-practices-updater` — audit grimoire against standards
  and propose fixes (script-based)
- Workflow 7 section in `clusters/07-devops/README.md` for "Audit grimoire against devops standards"
- `mcp-server/registry.json` — registered both skills as action tools

### Changed

- `ROADMAP.md` — added post-merge changelog tidy task to infrastructure section

---

## [1.6.3] — 2026-06-15

Infrastructure roadmap execution batch: MCP logging, install modes, uninstall scripts.

### Added

- `mcp-server/src/` — structured logging with Pino, health check endpoint,
  log rotation via pino-roll. Writes to `mcp-server/logs/` with cleanup on startup
- `install-all.sh` — `--update` mode (safely update existing installs),
  `--force` mode (overwrite without backup)
- `install-vscode.sh` — new `--apply` flag for non-interactive setup, `--dry-run` support
- `uninstall-all.sh` — remove grimoire-managed skills with `--dry-run` preview
- `uninstall-vscode.sh` — remove VS Code integration (prompts + MCP config)
- Timestamped backups for `settings.json` (keep last 5 versions) during install-vscode

### Fixed

- `install-vscode.sh` — now uses macOS `$HOME/Library/Application Support/Code/User/mcp.json`
  for MCP config (VS Code 1.100+ standard), not settings.json

---

## [1.6.2] — 2026-06-14

Fix MCP server compatibility with SDK 1.29.0 (Zod schema requirement).

### Fixed

- `mcp-server/src/index.ts` — replaced raw JSON Schema objects in `server.tool()`
  calls with Zod schemas. SDK 1.29.0+ no longer accepts JSON objects; this fixes
  "expected a Zod schema or ToolAnnotations" crash on startup

### Changed

- `mcp-server/package.json` — `@modelcontextprotocol/sdk` now at 1.29.0 (was 1.28.2)

---

## [1.6.1] — 2026-06-14

Fix MCP server registration to use VS Code's dedicated mcp.json file.

### Fixed

- `install-vscode.sh` now writes MCP server config to `mcp.json` instead of
  the legacy `settings.json` location (VS Code 1.100+ uses a dedicated file)
- Removes stale `"mcp"` key from `settings.json` during migration

### Added

- `.github/workflows/release-on-tag.yml` — auto-creates GitHub Release on tag push
- `scripts/release-backfill.sh` — reconciliation script for tag↔release drift
- Version-tag drift warning in `validate.yml` (annotation only, not a hard fail)
- CI enforcement section in `github-release-workflow` SKILL.md (reusable pattern)

---

## [1.6.0] — 2025-07-14

README standardisation across all public clusters + global roadmap.

### Added

- `ROADMAP.md` — auto-generated overview of 95 open items across 50 skills
- `scripts/roadmap-collect.sh` — generates roadmap from skill README checkboxes (supports `--json`)
- Multi-platform Installation section in all 50 public skill READMEs:
  - Claude Code (`cp -r` to `~/.claude/skills/`)
  - VS Code prompt file reference (`#skill-name` in Copilot Chat)
  - MCP tool registration note (action-type skills only)
- `> **Type:** action|instructional` metadata field added to all SKILL.md files

### Changed

- `validate.yml` readme-quality job now enforces standard on all public clusters
  (previously scoped to 01-meta only)
- Stale path references (`~/Claude/Skills/...`) replaced with relative paths

### Fixed


---

## [1.5.0] — 2026-06-13

Public/private cluster split via git submodule.

### Added

- `clusters-private/` git submodule pointing to `incendiary/grimoire-private`
- `scripts/init-private-submodule.sh` — skeleton generator for colleagues to create
  their own private submodule with the correct structure
- `grimoire-private` repo with full security posture (gitleaks, TruffleHog,
  detect-secrets, dependabot, CI validation)

### Changed

- `install-all.sh`: scans `clusters-private/clusters/` if submodule is initialised
- `build.sh`: generates prompt files from private clusters if present
- `validate.yml`: skips `clusters-private/` (private repo has its own CI)
- `README.md`: updated clusters table (7 public + 2 private), added Private
  Submodule section, updated Skills Index
- `clusters/README.md`: updated cluster index, added private cluster instructions
- `CHANGELOG.md`: back-filled v1.1.0–v1.3.4 with actual commit messages
- `VERSION`: 1.4.2 → 1.5.0

---

## [1.4.2] — 2026-06-13

Install script, documentation, and version alignment.

### Changed

- `install-vscode.sh`: auto-detects VS Code `settings.json` (macOS, Linux, Windows),
  deep-merges `chat.promptFilesLocations` and `mcp.servers.grimoire` using `node -e`.
  Supports `--apply` (non-interactive), `--dry-run`, and interactive confirmation.
- `README.md`: full rewrite for clarity — Quick Start / Architecture / Clusters /
  Skills Index structure. Removed Claude Code tutorial (moved to `clusters/README.md`).
  Added 13 missing skills to the index.
- `clusters/README.md`: added "How Claude Code skills work" section (moved from
  main README). Fixed stale `loadout/` reference. Updated cluster 05/06 descriptions.
- `mcp-server/package.json`: version aligned from `0.1.0` to `1.4.2` (single source
  of truth: `VERSION` file).

### Fixed

- `CHANGELOG.md`: back-filled entries for v1.1.0–v1.4.1 (previously undocumented).

---

## [1.4.1] — 2026-06-12

Dependency upgrades and identity sanitisation.

### Changed

- Bumped all npm dependencies to latest: `@modelcontextprotocol/sdk` 1.29.0,
  `vitest` 4.1.8, `typescript` 6.0.3, `eslint` 10.4.1, `tsx` 4.22.4.
- Resolved all npm audit vulnerabilities (esbuild transitive via vitest).

### Security

- Rewrote git history with `git-filter-repo` to remove corporate email from
  author/committer fields across all commits.

---

## [1.4.0] — 2026-06-11

Multi-platform delivery: VS Code prompt files + MCP server.

### Added

- `mcp-server/` — TypeScript MCP server exposing action skills as callable tools.
  Uses `@modelcontextprotocol/sdk`, stdio transport, reads `registry.json` at startup.
- `mcp-server/registry.json` — declares 16 action skills (3 from 01-meta, 13 from 07-devops).
- `mcp-server/src/__tests__/registry.test.ts` — bidirectional validation (7 tests):
  every registry entry has a valid `SKILL.md`, every action `SKILL.md` is in the registry.
- `build.sh` — generates `.prompt.md` files from `SKILL.md` source to `prompts/` (gitignored).
- `install-vscode.sh` — one-command VS Code setup (build MCP + generate prompts).
- `.github/workflows/ci-mcp.yml` — TypeScript CI (build, lint, test), path-filtered.
- `.github/workflows/secret-scan.yml` — gitleaks v3 + TruffleHog on push/PR.
- `Type:` field added to all skills (`instructional` or `action`).

### Changed

- `validate.yml`: added `registry-sync` job for bidirectional SKILL.md ↔ registry validation.
- `CLAUDE.md`: documented multi-platform delivery architecture.

---

## [1.3.0] — 2026-06-06


### Added


---

## [1.3.1] — 2026-06-07

### Added

- `07-devops/npm-lockfile-integrity` — content-hash dependency verification skill

---

## [1.3.2] — 2026-06-07

### Added

- `07-devops/npm-provenance-attestation` — Sigstore build transparency verification skill

---

## [1.3.3] — 2026-06-08

### Added

- `07-devops/python-lockfile-integrity` — content-hash enforcement for
  pip, poetry, pipenv, and uv lockfiles

---

## [1.3.4] — 2026-06-09

### Added

- `01-meta/karpathy-spec` — spec generation skill
- `01-meta/karpathy-verify` — implementation verification skill
- `01-meta/karpathy-environment` — environment/context gathering skill
- `CLAUDE.md` — project-level delivery workflow conventions

---

## [1.2.0] — 2026-06-04


### Added

- `07-devops`: utility scripts for four skills

### Changed

- Roadmap-sync: ticked Ship items across 30 skill READMEs

---

## [1.2.1] — 2026-06-04

### Added

- `05-technical/test-bootstrap` skill

---

## [1.2.2] — 2026-06-04

### Added


---

## [1.2.3] — 2026-06-04

### Fixed


---

## [1.2.4] — 2026-06-04

### Changed


---

## [1.2.5] — 2026-06-05

### Added

- `01-meta/task-decomposer` skill
- `01-meta/task-handoff` skill

---

## [1.2.6] — 2026-06-05

### Added

- Cat 5 D1: meta utility scripts

---

## [1.2.7] — 2026-06-05

### Added

- Cat 5 D2: incident and risk templates

---

## [1.2.8] — 2026-06-05

### Added

- Cat 5 D3: iOS signing scripts

---

## [1.2.9] — 2026-06-05

### Added


---

## [1.2.10] — 2026-06-05

### Added

- `07-devops/readme-version-pin` skill

---

## [1.2.11] — 2026-06-05

### Added

- `07-devops/docker-ghcr-publish` skill

---

## [1.2.12] — 2026-06-06

### Added

- Cat 5 D5: devops remaining scripts and config templates

### Changed

- `validate.yml`: added `workflow_dispatch` trigger

---

## [1.1.0] — 2026-06-02

### Added


### Changed

- Updated invocation example in main README to use `repo-compass`

---

## [1.0.0] — 2026-06-01

Full roadmap delivery. All promoted skills built out and verified.
Repo migrated from `loadout` to `grimoire`; employer references removed from working tree and history.

### Added

- `07-devops/repo-compass` — new skill: session-start orientation combining GitHub platform
  state with README roadmap cross-check; prevents "all clean" false reports
- `07-devops/repo-publication-prep`: `find-large-files.sh`, `audit_history.sh`, `detect-language.sh`;
  expanded SKILL.md pre-commit version pinning section
- `07-devops/github-history-wipe`: `capture-releases.sh`, `recreate-releases.sh`;
  archived-repo unarchive/re-archive step; author email override guidance
- `07-devops/repo-security-bootstrap`: `bootstrap-security.sh` (handles archived repos),
  `gitleaks-config-template.toml` with parameterised corporate-refs placeholders
- `07-devops/python-ci-template`: `check-ci-ready.sh`, `ci-no-tests.yml`, `ci-requirements-only.yml`;
  variant selection table; Jython exception section with minimal CI template
- `07-devops/dotnet-ci-template`: `format-check.sh`, `ci-cross-platform.yml`, `ci-windows-only.yml`;
  variant selection table; net6.0 → net8.0 upgrade path
- `07-devops/project-delivery-workflow`: monorepo variant section; required-reviewer guidance;
  post-delivery 7-step checklist
- `01-meta/skill-vetter`: `vetting-checklist.md`; PyPI reputation step; session-skill-extractor cross-link
- `01-meta/github-authored-repos`: `list-authored.sh`; fork-detection one-liner; CLAUDE.md sync guidance

### Changed

- Repo renamed `loadout` → `grimoire`
- All employer/platform references removed (working tree and history wiped)
- Skills Index updated: all `📋 promoted` entries promoted to `✅ complete`

---

## [0.1.0] — 2026-06-01

Initial versioned release. Establishes the versioning scheme, changelog, and CI
validation pipeline. All skills built out prior to this version are captured below
as pre-release history.

### Added

- `VERSION` file (semver baseline)
- `CHANGELOG.md` (this file)
- `.github/workflows/validate.yml` — shellcheck on all `.sh` files + skill structure
  validation (every skill directory must have `SKILL.md` and `README.md`)

---

## Pre-release history

The following work was completed before versioning was introduced. Recorded here for
reference; no version numbers are associated with these changes.

### Skills built out (complete)

- `01-meta`: `session-skill-extractor`, `skill-vetter`, `test-before-asking`,
  `cwd-verification`, `verify-code-version`, `mid-task-checkin`
- `02-comms`: `tone-check`, `human-rewrite`, `executive-translate`
- `03-incident`: `incident-ask-builder`, `incident-appendix`, `risk-to-action`
- `04-security`: `ios-signing-risk`
- `07-devops`: `python-ci-lint-precheck`, `format-before-commit`,
  `portfolio-readme-generator`, `pre-commit-aware-commits`, `github-release-workflow`,
  `git-push-protocol-handler`, `roadmap-sync`, `terraform-checkov-skips`,
  `terraform-aws-syntax`, `terraform-version-compat`, `project-delivery-workflow`

### Skills promoted (extracted, pending build-out)

- `01-meta`: `github-authored-repos`
- `07-devops`: `repo-publication-prep`, `github-history-wipe`, `repo-security-bootstrap`,
  `python-ci-template`, `dotnet-ci-template`
