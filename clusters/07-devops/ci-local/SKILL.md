---
name: ci-local
description: "Runs this repo's GitHub Actions workflow steps locally before pushing, auto-fixes Black/Ruff and prettier/eslint when tool versions match CI, and installs pre-commit (fast, informational) or pre-push (full, blocking) hooks. Use when asked to 'run CI locally', 'test before pushing', 'preview what CI will do', or 'gate my pushes on CI'. For a quick Python lint only use py-lint."
---
# ci-local

> **Status:** COMPLETE
> **Cluster:** 07-devops
> **Type:** action
> **Formerly:** merged from two earlier skills; see `scripts/renamed-skills.txt`
> **Script:** `local-ci.sh` (name kept so existing hooks and docs keep working)

## Description
Run your GitHub Actions workflows locally before pushing. Discovers every `.github/workflows/*.yml` with a real YAML parser, extracts each job's `run:` steps, executes them, and reports **only what actually ran** — auto-fixing failures where a known fixer exists (black, ruff check, ruff format) *only when the tool version matches CI's pin*. A normal run exits 0; it never breaks your shell.

> **Two hook modes, in one skill — and it never clobbers an existing hook.**
> - `--install-hook pre-commit` → runs the **fast lint subset**, report-only (never blocks a commit or changes files).
> - `--install-hook pre-push` → runs the **full workflow, fail-closed** (`--gate`): blocks a red push.
>
> A pre-existing hook in the slot (the pre-commit framework, gitleaks, your own) is **preserved
> as a sidecar and still runs first** — installs *complement*, never overwrite. A normal run with
> no ci-local hook yet auto-installs the pre-push gate (chaining anything present). Uninstall with
> `rm .git/hooks/<slot>` (and `mv .git/hooks/<slot>.local-ci-prev` back if it chained one).

Invoke when: "run CI locally", "test before pushing", "check linting locally", "shift left testing", "preview what CI will do", "gate my pushes on CI", "validate before push", "run CI checks locally", "install pre-push hook", "check everything before pushing".

## Context needed
- `.github/workflows/*.yml` (nothing to do without at least one)
- `python3` with PyYAML (fails closed if missing, and prints the command that installs it in the repo's virtual environment)
- Local tooling for whatever the discovered `run:` steps invoke (python, node, etc.) — ideally inside the repo's own `venv`/`.venv`

---

## The core model (why earlier versions kept breaking)

"Run CI locally" hides a fork: CI is a hermetic from-scratch environment (exact pinned tools, stop-on-first-failure, no leftover state); your laptop is persistent and messy (global tools on PATH, stale venvs, leftover `node_modules`). Past bugs all came from doing a CI-thing and a laptop-thing at once — the worst being *auto-fixing files with a global-PATH tool version that CI doesn't use*, silently corrupting correct code.

The rule that resolves it, and that everything below follows from:

> **This tool only *writes* (auto-fixes) when it has *verified* its tool version matches what CI pins. Otherwise it reads and reports only.**

## How it works

1. **Activate the project's venv.** `venv/`/`.venv/` at the repo root is activated first (never the caller's global PATH). If absent, a warning prints and checks run against PATH tools as-is.
2. **Discover.** Parse every `.github/workflows/*.yml`/`*.yaml` with `python3` + PyYAML. Honour each step's effective `working-directory` (step → job `defaults.run` → workflow `defaults.run`). Also parse the versions CI **pins** for its tools (from `pip install X==Y` steps and `-r requirements*.txt` files). A tool pinned at two different versions counts as unpinned.
3. **Classify.**
   - **CI-only → skipped, never run**, with a printed reason: `${{ }}` contexts (in the command, the step's `env` or its `working-directory`), secrets, any `gh` command, publish and deploy commands (`git push`, `npm publish`, `twine upload`, `docker push`, `terraform apply`, `kubectl`, `aws`, `ssh` and similar), any `GITHUB_*` variable or file, or OS package installs (`sudo`/`apt-get`/`yum install`/`apk add`).
   - **Conditional steps and jobs → skipped**, because only GitHub can evaluate the `if:`; `always()`, `success()` and `!cancelled()` still run. Jobs with an `environment:`, and workflows that no push or pull request starts (tag, release, schedule or manual only), are skipped too.
   - **Steps with any `env:` (workflow, job or step) → skipped:** ci-local does not apply it, and running the step without it may do something else.
   - **Steps with a `shell:` other than `bash` or `sh` → skipped.** `shell: bash` runs with `pipefail`, as on GitHub.
   - The publish and deploy list matches command text. A deploy hidden behind a neutral name (`make ship`) still runs, so check `--list` before installing the gate.
   - **`uses:` steps and reusable workflows → skipped and counted as CI-only**, so a gitleaks or trufflehog action shows up as unverified. `actions/checkout` and `setup-*` actions are left out because they check nothing.
   - Everything else is **runnable**.
   - Each job is heuristically tagged `lint`/`test`/`other` by name (for `--lint`/`--test` filtering only — never affects pass/fail).
4. **Toolchain vs CI.** For each fixable tool the run will use (`black`/`ruff`), compare the locally-resolved version to CI's pin and print the verdict: **match** (auto-fix enabled), **mismatch** (auto-fix disabled, report-only, suggests `--sync`), **CI unpinned** (unverifiable → report-only), or **not installed**.
5. **Execute** in file order. Every runnable step actually runs, judged by **exit code**. A job **stops at its first failed step** — later steps in that job are skipped, exactly as CI does, so stale local state can't make them look like they passed. Only exit code 127 (missing command or shim) is reported as a distinct **toolchain issue**, not a code failure; a missing path such as `./script.sh` still fails. A failure allowed by a literal `continue-on-error: true` is listed separately, neither passed nor blocking. Steps run with `CI=true` and no input, and their `git config --global` writes go to a temporary file that includes your real config. `git config --global <name>` reads inside a step don't see the real config.
6. **Auto-fix — only when version-verified.** On a `black`, `ruff check` or `ruff format` failure, the fixer runs the step's own command in write mode, so its scope matches CI, but **only if** step 4 confirmed the version matches CI's pin (or `--sync` built a matched env). Otherwise it's skipped with a message. This is the guarantee that it can never corrupt correct files with the wrong formatter version.
7. **Report.** Counts only steps actually executed; says `0 steps executed` explicitly when nothing ran.
8. **Offer/install the hook.** If no ci-local hook exists in either slot: auto-install the **pre-push gate** (prompt when interactive, else install), *chaining* any hook already there — never clobbering. Skipped once a ci-local hook is present, and never offered when running as a hook itself (`--gate`).

**`--sync`** installs the `black` and `ruff` versions CI pins (nothing else) in an ephemeral venv inside `.git/` (never your own venv, never global, never in the work tree), so mismatched tools become verified and auto-fix becomes safe. Falls back to report-only if pins can't be found or `pip install` fails.

**Exit code.** A normal run always exits **0** (never breaks your shell). Under `--gate` (used by the fail-closed pre-push hook) it exits non-zero on a genuine check failure so the push is blocked, printing `VALIDATION FAILED: push blocked`. It also exits non-zero when an auto-fix changed files, because the commit being pushed does not contain the fix: it names the files, and you commit them and push again. Files that were already modified are not listed unless the fixer changed them. A *local toolchain gap* (a tool CI has that you don't) is reported and does **not** gate by default, since it isn't evidence the push is bad. Pass `--strict` (implies `--gate`) to make a missing tool block too (fully fail-closed).

**Skipped steps are always printed.** Every run, including a run as the hook, prints the `Discovered` list first, where each CI-only step appears as `skip  <name>  (<reason>)`. Treat skipped steps as unverified, not passing.

## Hooks — commit vs push, never clobber

The commit and push slots do different jobs, and this one skill installs into either:

| Slot | `--install-hook` | Runs | Behaviour |
|------|------------------|------|-----------|
| `pre-commit` | `--install-hook pre-commit` | fast **lint** subset | report-only — never blocks a commit or changes files |
| `pre-push` | `--install-hook pre-push` (also the auto-install default) | **full** workflow, `--gate` | fail-closed — blocks a red push (`git push --no-verify` to bypass once) |

**Chaining, not clobbering.** If the slot already holds a hook you didn't install here (the pre-commit framework, gitleaks, your own), it's moved to `.git/hooks/<slot>.local-ci-prev` and the installed wrapper **runs it first, honouring its exit code** — so a chained secret-scanner keeps its blocking power. Hooks go where git looks for them (linked worktrees included). If `core.hooksPath` is set, the installer refuses, because that directory may serve every repo or hold tracked files. Re-installing our own hook is idempotent (it won't chain itself). If another tool has since rewritten the slot, so both the slot and the sidecar hold foreign hooks, the installer stops and changes nothing. This is the fix for the trap where the old version silently overwrote a framework's `pre-commit` hook and disabled secret scanning.

## Usage

```bash
# Discover and run every runnable step in every workflow
bash local-ci.sh

# Only steps from jobs whose name looks lint-related / test-related
bash local-ci.sh --lint
bash local-ci.sh --test

# Restrict to one workflow file (substring match)
bash local-ci.sh --workflow validate.yml

# Show what would run, without executing anything (side-effect free)
bash local-ci.sh --dry-run
bash local-ci.sh --list

# Build CI's exact pinned toolchain (ephemeral venv in .git/) and run against
# it — makes mismatched black/ruff match CI, enabling safe auto-fix
bash local-ci.sh --sync

# Install a hook directly (chains any existing hook, never clobbers):
bash local-ci.sh --install-hook pre-commit   # fast lint, report-only
bash local-ci.sh --install-hook pre-push      # full CI, fail-closed gate
bash local-ci.sh --install-hook               # defaults to pre-push

# Exit non-zero on a real failure (what the pre-push hook runs under the hood)
bash local-ci.sh --gate

# Also fail on a missing local tool (fully fail-closed); bake it into the hook
bash local-ci.sh --strict
bash local-ci.sh --install-hook pre-push --strict

# Run without offering or auto-installing a hook (also overrides --install-hook,
# so the MCP tool cannot install one)
bash local-ci.sh --no-hook
```

## Example output

```
=== GitHub Actions — Local Run ===

=== Discovered ===
  run   validate.yml › shellcheck › Lint all shell scripts
  skip  validate.yml › shellcheck › Install shellcheck  (OS package/setup step)
  run   ci-mcp.yml › build › build

Runnable: 2   Skipped (CI-only): 1

Running: validate.yml › shellcheck › Lint all shell scripts...
✓ PASS
Running: ci-mcp.yml › build › build...
✗ FAIL (exit 1)
npm error ...

=== Summary ===
Ran: 2 executed, 1 passed, 1 failed, 1 skipped (CI-only)
Manual attention needed: 1 job(s)
  - ci-mcp.yml › build › build
⚠️  1 issue(s) require manual review.
```

## Limitations

- **Auto-fix covers black/ruff and prettier/eslint only.** Other failures are reported only; fix manually.
- **Black/Ruff are fixed only in steps that are a plain list of commands.** Steps with subshells, pipes, `;`, variables, loops, conditionals or comments are report-only, because a fix could touch files the step never checked.
- **prettier/eslint fix only when CI runs `npm ci`** (so `package-lock.json` is CI's pin) and the job's local `node_modules` has the same version. The fix re-runs the step's own command in write mode (`--fix`, or prettier `--check` → `--write`), including through a one-line `npm run <script>`; a multi-command step or script is report-only. Not shown in the toolchain table, since `node_modules` only exists after the job's `npm ci` step runs.
- **Version parity is only verified for black/ruff and prettier/eslint.** Other tools (pytest, mypy, etc.) run with whatever's on PATH/in the venv; the tool doesn't check their versions against CI. It never *writes* with them, so this is a reporting-accuracy caveat, not a corruption risk.
- **Pin detection covers** inline `pip install X==Y`, `-r` requirements and `-c` constraints files, `poetry.lock` when CI runs `poetry install`, `uv.lock` when CI runs `uv sync`, and exact `==` pins in `pyproject.toml` when CI installs the project. Ranges (`^`, `~=`, `>=`) and versions baked into a container image read as "CI unpinned" → report-only, and `--sync` cannot help there.
- **Without a venv and without `--sync`, `pip install` steps run against your ambient Python** (they're real CI commands, so they execute) — which can touch your user/global site-packages. Use a project `venv`/`.venv`, or `--sync` (isolated ephemeral env), to keep installs contained.
- **The gate checks the working tree, not the commit.** If you push again without committing an auto-fix, the checks pass on the fixed files and the unfixed commit goes out.
- **CI-only steps are skipped, not simulated.** Actions, and anything gated on GitHub context, secrets, or OS package installs won't be verified locally; check those in CI.
- **Faithful to CI, including CI's blind spots.** Commands run verbatim, so local drift shows up: a newer local `shellcheck` may flag more than CI's pinned one, and a local `node_modules`/`.venv` can widen a `find` in a CI command.
- **`npm ci` and other dependency steps run as written.** They are validation, not CI-only, so a stale local lockfile legitimately fails the check.
- **No cross-job graph.** `needs:` ordering and `strategy.matrix` expansion aren't modelled — steps run in file order. Stop-on-failure is enforced *within* a job, not across dependent jobs.

---

## Migrating from pre-push-validation

`pre-push-validation` is removed; its behaviour lives here. Its hook in `.git/hooks/pre-push`
calls `pre-push-validation.sh`, which no longer exists. **Remove that hook before installing
this skill's pre-push hook** (`rm .git/hooks/pre-push`), otherwise the installer chains it as a
foreign hook and every push fails on the missing script. Then run
`bash local-ci.sh --install-hook pre-push` (add `--strict` for the old fail-on-missing-tool
behaviour). Only one tool should own `.git/hooks/pre-push` per repo.

## Integration with other skills

- **py-lint:** narrower, Python-only formatting check; this skill's auto-fix covers the same ground plus arbitrary `run:` steps.
- **orient-morning-run:** use after pushing to catch what CI found on the morning audit.

---
