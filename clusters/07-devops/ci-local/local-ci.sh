#!/bin/bash
# local-ci.sh (ci-local skill) — Run your GitHub Actions workflows locally, before you push.
#
# Discovers .github/workflows/*.yml with a real YAML parser, extracts each
# job's `run:` steps, executes them in file order (stopping a job at its
# first failed step, as CI does), and reports only what actually ran.
#
# Core safety rule (writing): only *writes* (auto-fixes with black/ruff) when
# it has *verified* its tool version matches what CI pins in the workflow.
# Otherwise it reads and reports only — using a mismatched tool version and
# then auto-fixing with it can corrupt correct files (CI's Black and yours can
# format differently across versions). `--sync` installs CI's pinned black and
# ruff in an ephemeral venv (inside .git/, never your own venv).
#
# Hooks (never clobber): can install itself into a git hook slot —
#   --install-hook pre-commit  → fast lint subset, report-only (never blocks or fixes)
#   --install-hook pre-push    → full run, fail-closed (--gate; blocks a red push)
# A pre-existing hook in the slot (e.g. the pre-commit framework / gitleaks) is
# preserved as a sidecar and still runs first — installs COMPLEMENT, never
# overwrite. A normal run auto-installs the pre-push gate if no local-ci hook
# exists yet.
#
# Exit code: 0 by default (a normal run never breaks your shell). With --gate,
# non-zero on a genuine check failure, or when an auto-fix changed files (the
# commit being pushed lacks the fix), so the pre-push hook blocks the push.
# --strict also counts local toolchain gaps (missing tools) as failures.
# --no-hook never offers or installs a hook, and overrides --install-hook.
# --report-only runs the checks without auto-fixing (used by the pre-commit hook).

set -u
# Git sets these for hooks; a step that runs git elsewhere would act on this repo instead.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX

# Color codes
GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# Default configuration
REPO_ROOT="."
DRY_RUN=false
LIST_ONLY=false
JOB_TYPE="all"  # all, lint, test
WORKFLOW_FILTER=""
SYNC_REQUESTED=false  # --sync: build CI's pinned toolchain before running
GATE=false            # --gate: exit non-zero on real failures (for a blocking hook)
STRICT=false          # --strict: toolchain gaps also fail the gate (implies --gate)
NO_HOOK=false         # --no-hook: never offer or auto-install a hook
REPORT_ONLY=false     # --report-only: never auto-fix
STEP_PIPEFAIL=""      # non-empty when the step being run says `shell: bash`
HARD_FAILURES=0       # count of genuine check failures (excludes local toolchain gaps)

# Results tracking
declare -a PASSED_JOBS=()
declare -a FAILED_JOBS=()
declare -a FIXED_JOBS=()
declare -a ALLOWED_FAILURES=() # failed, but CI's continue-on-error lets them
declare -a SKIPPED_JOBS=()
declare -a SKIPPED_AFTER_FAILURE=()
declare -a FAILED_JOB_KEYS=()  # bash 3.2 (macOS default) has no associative
                               # arrays; linear-search this instead — job
                               # counts are small enough that it's fine.
declare -a PIN_TOOLS=()        # CI-pinned tool names, parsed from workflows'
declare -a PIN_VERS=()         # own `pip install X==Y` / requirements files.
RAN_ANY=false
GATE_FIXED_FILES=""            # --gate: files an auto-fix changed, one per line

job_has_failed() {
    local key="$1" k
    # Guard against expanding an empty array under `set -u` — bash 3.2
    # (macOS's stock /bin/bash) treats "${arr[@]}" on a never-populated
    # array as an unbound-variable error, unlike bash 4+.
    [[ ${#FAILED_JOB_KEYS[@]} -eq 0 ]] && return 1
    for k in "${FAILED_JOB_KEYS[@]}"; do
        [[ "$k" == "$key" ]] && return 0
    done
    return 1
}

# --- Tool version parity with CI -------------------------------------------
# The core safety rule: this tool may only *write* (auto-fix) when it has
# *verified* its tool version matches what CI pins. Otherwise it reads and
# reports only. Everything below implements that check.

# Version CI pins for a tool (parsed from the workflows), or "" if unpinned.
pin_for_tool() {
    local tool="$1" i
    [[ ${#PIN_TOOLS[@]} -eq 0 ]] && { echo ""; return; }
    for i in "${!PIN_TOOLS[@]}"; do
        [[ "${PIN_TOOLS[$i]}" == "$tool" ]] && { echo "${PIN_VERS[$i]}"; return; }
    done
    echo ""
}

# Locally-resolved version of a tool (in the currently active env), or "".
local_tool_version() {
    local tool="$1" out
    command -v "$tool" >/dev/null 2>&1 || { echo ""; return; }
    out=$("$tool" --version 2>&1) || true
    echo "$out" | grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -1
}

# Auto-fix is permitted only when the tool version is verified against CI's
# pin — either because we synced CI's exact toolchain, or because the local
# version already equals the pin. Unpinned-in-CI or not-installed => no.
tool_can_autofix() {
    local tool="$1" pin lv
    pin=$(pin_for_tool "$tool"); [[ -z "$pin" ]] && return 1
    lv=$(local_tool_version "$tool"); [[ -z "$lv" ]] && return 1
    [[ "$lv" == "$pin" ]]
}

# The black / ruff check / ruff format commands a step really runs, one per
# line, plus any `cd`, so a fix has the same scope as the check. Matches only at
# the start of a command: "trufflehog" and "pip install ruff" are not Ruff runs.
# Launchers and paths are dropped so the fix uses the PATH tool we verified.
formatter_commands() {
    printf '%s\n' "${1//\\$'\n'/ }" | tr ';&|' '\n' | sed -nE \
        -e 's#^[[:space:]]*(cd[[:space:]].*)#\1#p' \
        -e 's#^[[:space:]]*((uv|poetry) run |python[0-9.]* -m |[^[:space:]]*/)?(black|ruff (check|format))([[:space:]]|$)#\3 #p'
}

# Does any runnable step actually invoke this tool? (So we only report on
# tools the run will exercise.)
runnable_mentions() {
    local tool="$1" e b c
    [[ ${#RUNNABLE[@]} -eq 0 ]] && return 1
    for e in "${RUNNABLE[@]}"; do
        b="${e##*|}"
        c=$(echo "$b" | base64 -d 2>/dev/null)
        formatter_commands "$c" | grep -q "^$tool " && return 0
    done
    return 1
}

# Print one line of parity status for a fixable tool that the run will use.
print_tool_status() {
    local tool="$1" pin lv
    runnable_mentions "$tool" || return 0
    pin=$(pin_for_tool "$tool")
    lv=$(local_tool_version "$tool")
    if [[ -z "$lv" ]]; then
        echo -e "  ${YELLOW}• $tool not installed locally${NC} — its step will report a toolchain issue"
    elif [[ -z "$pin" ]]; then
        echo -e "  ${YELLOW}⚠ $tool $lv local; CI does not pin one version${NC} — parity unverifiable, auto-fix disabled (report-only)"
    elif [[ "$lv" == "$pin" ]]; then
        echo -e "  ${GREEN}✓ $tool $lv${NC} matches CI pin — auto-fix enabled"
    else
        echo -e "  ${RED}⚠ $tool local $lv ≠ CI pin $pin${NC} — results may differ; auto-fix disabled (report-only). Re-run with ${BLUE}--sync${NC} to match CI."
    fi
}

# Print the toolchain-vs-CI section, if the run uses any fixable tool.
print_toolchain_section() {
    runnable_mentions black || runnable_mentions ruff || return 0
    echo -e "${BLUE}=== Toolchain vs CI ===${NC}"
    print_tool_status black
    print_tool_status ruff
    echo ""
}

# --sync: build an ephemeral, CI-matched venv from the workflows' own pins.
# Lives inside .git/ so it is never tracked, never in the work tree, and
# never mutates the developer's own venv or global tools. Falls back to
# report-only (returns non-zero) on any problem, never aborts the run.
build_sync_env() {
    # Only these two: pins also hold npm tools and pyproject.toml keys, and pip would
    # fetch whatever PyPI has under those names.
    local git_dir venv_dir specs=() tool pin
    for tool in black ruff; do
        pin=$(pin_for_tool "$tool")
        [[ -n "$pin" ]] && specs+=("$tool==$pin")
    done
    if [[ ${#specs[@]} -eq 0 ]]; then
        echo -e "${YELLOW}--sync: no workflow pins black or ruff — nothing to build; staying report-only.${NC}"
        echo ""
        return 1
    fi
    git_dir=$(git rev-parse --git-dir 2>/dev/null) || {
        echo -e "${YELLOW}--sync: not inside a git repo — staying report-only.${NC}"; echo ""; return 1; }
    venv_dir="$git_dir/gal-venv"

    echo -e "${BLUE}=== --sync: building CI-matched environment ===${NC}"
    echo "  location: $venv_dir (ephemeral, outside the work tree)"
    if [[ ! -d "$venv_dir" ]]; then
        if ! python3 -m venv "$venv_dir" >/dev/null 2>&1; then
            echo -e "  ${RED}✗ could not create venv — staying report-only.${NC}"; echo ""; return 1
        fi
    fi
    local old_path="$PATH" old_venv="${VIRTUAL_ENV:-}"
    # shellcheck disable=SC1091
    source "$venv_dir/bin/activate" 2>/dev/null || {
        echo -e "  ${RED}✗ could not activate venv — staying report-only.${NC}"; echo ""; return 1; }

    echo "  pip install ${specs[*]}"
    if pip install --quiet --upgrade "${specs[@]}" >/dev/null 2>&1; then
        echo -e "  ${GREEN}✓ CI-matched environment ready${NC} ($(command -v python3))"
        echo ""
        return 0
    fi
    PATH="$old_path"
    if [[ -n "$old_venv" ]]; then export VIRTUAL_ENV="$old_venv"; else unset VIRTUAL_ENV; fi
    echo -e "  ${RED}✗ pip install failed — staying report-only with existing tools.${NC}"
    echo ""
    return 1
}

INSTALL_HOOK_ONLY=false
INSTALL_HOOK_SLOT="pre-push"   # default slot for --install-hook / auto-install

# Parse arguments
while [[ $# -gt 0 ]]; do
    case "$1" in
        --dry-run) DRY_RUN=true; shift ;;
        --list) LIST_ONLY=true; shift ;;
        --lint) JOB_TYPE="lint"; shift ;;
        --test) JOB_TYPE="test"; shift ;;
        --workflow) WORKFLOW_FILTER="$2"; shift 2 ;;
        --sync) SYNC_REQUESTED=true; shift ;;
        --gate) GATE=true; shift ;;
        --strict) STRICT=true; GATE=true; shift ;;
        --no-hook) NO_HOOK=true; shift ;;
        --report-only) REPORT_ONLY=true; shift ;;
        --install-hook)
            INSTALL_HOOK_ONLY=true
            # Optional slot argument: --install-hook pre-commit|pre-push
            case "${2:-}" in
                pre-commit|pre-push) INSTALL_HOOK_SLOT="$2"; shift 2 ;;
                *) shift ;;
            esac
            ;;
        *) REPO_ROOT="$1"; shift ;;
    esac
done

# Absolute path to this script, so the installed hook works from any repo layout.
# Resolved before the cd, which would break a relative invocation path.
SCRIPT_PATH="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"

cd "$REPO_ROOT" || exit 1

HOOK_MARKER="# managed-by: local-ci"

# Where git looks for hooks: in a linked worktree .git is a file, not a directory.
hooks_dir() {
    git rev-parse --git-path hooks 2>/dev/null
}

# True if our hook is already installed in either slot.
have_our_hook() {
    local dir
    dir=$(hooks_dir) || return 1
    grep -q "$HOOK_MARKER" "$dir/pre-commit" 2>/dev/null && return 0
    grep -q "$HOOK_MARKER" "$dir/pre-push"   2>/dev/null && return 0
    return 1
}

# Write our wrapper into a slot, *complementing* whatever is already there —
# never clobbering it. A pre-existing foreign hook (e.g. the pre-commit
# framework / gitleaks) is preserved as a sidecar and still runs first; our
# wrapper chains it. Our own hook is simply regenerated (idempotent).
install_to_slot() {
    local slot="$1" invocation="$2"
    local dir hook sidecar moved=false
    # core.hooksPath may be shared by every repository, or hold tracked files: never write there.
    if git config --get core.hooksPath >/dev/null 2>&1; then
        echo -e "  ${RED}✗ $slot hook not installed:${NC} core.hooksPath is set, so git ignores this repo's own hooks."
        echo "    Call $SCRIPT_PATH from your $slot hook yourself, or unset core.hooksPath and install again."
        return 1
    fi
    dir=$(hooks_dir) || { echo -e "  ${RED}✗ $slot hook not installed:${NC} not a git repository."; return 1; }
    hook="$dir/$slot"
    sidecar="$dir/${slot}.local-ci-prev"
    mkdir -p "$dir" || return 1

    if [[ -e "$hook" ]] && ! grep -q "$HOOK_MARKER" "$hook" 2>/dev/null; then
        # Foreign hook present — preserve it, never destroy it.
        if [[ -e "$sidecar" ]]; then
            echo -e "  ${RED}✗ $slot hook not installed:${NC} both $hook and $sidecar hold hooks that are not ours."
            echo "    Merge the two into $hook (or delete the one you no longer need), remove $sidecar, then install again."
            return 1
        fi
        mv "$hook" "$sidecar" || return 1
        moved=true
        chmod +x "$sidecar" 2>/dev/null || true
        echo -e "  ${BLUE}chained existing $slot hook${NC} → ${slot}.local-ci-prev (still runs first)"
    fi

    # The wrapper always runs the sidecar first (if present) and honours its
    # exit code, so a chained gitleaks/framework hook keeps its blocking power.
    cat > "$hook" <<HOOK || { [[ "$moved" == true ]] && mv -f "$sidecar" "$hook"; echo -e "  ${RED}✗ $slot hook not installed:${NC} cannot write $hook"; return 1; }
#!/bin/bash
$HOOK_MARKER — do not remove this line; it marks the hook as ours.
# Runs any pre-existing hook first (preserved as ${slot}.local-ci-prev),
# then local-ci. Regenerate: bash "$SCRIPT_PATH" --install-hook $slot
_lci_dir="\$(cd "\$(dirname "\$0")" && pwd)"
_lci_prev="\$_lci_dir/${slot}.local-ci-prev"
if [ -x "\$_lci_prev" ]; then
  "\$_lci_prev" "\$@" || exit \$?
fi
cd "\$(git rev-parse --show-toplevel)" || exit 0
$invocation
HOOK
    chmod +x "$hook"
}

# Install our hook into a slot with slot-appropriate behaviour:
#   pre-commit → fast lint subset, informational (never blocks)
#   pre-push   → full run, fail-closed (--gate: blocks a red push)
install_hook() {
    local slot="${1:-pre-push}"
    case "$slot" in
        pre-commit)
            install_to_slot pre-commit \
"bash \"$SCRIPT_PATH\" --lint --report-only || true
exit 0" || return 1
            echo -e "${GREEN}✓ pre-commit hook installed${NC} (fast lint, report-only — never blocks or changes files)"
            ;;
        pre-push)
            install_to_slot pre-push \
"exec bash \"$SCRIPT_PATH\" --gate$([[ "$STRICT" == true ]] && echo ' --strict')" || return 1
            echo -e "${GREEN}✓ pre-push hook installed${NC} (full CI, fail-closed — blocks a red push; bypass once with 'git push --no-verify')"
            ;;
        *)
            echo -e "${RED}unknown hook slot: $slot${NC} (use pre-commit or pre-push)"
            return 1
            ;;
    esac
    local dir
    dir=$(hooks_dir)
    echo "   Uninstall: rm $dir/$slot   (if it chained a prior hook, mv $dir/${slot}.local-ci-prev back)"
}

# On a normal run with no local-ci hook anywhere, auto-install the pre-push
# gate — the correct slot for "run CI before pushing", usually free (frameworks
# live in pre-commit), and it *chains* rather than clobbers anything present.
# Interactive: ask. Non-interactive: install (chaining keeps it safe).
maybe_install_hook() {
    [[ "$NO_HOOK" == true ]] && return 0
    if have_our_hook; then
        echo -e "${GREEN}✓ local-ci hook already installed${NC}"
        return 0
    fi
    if [[ -t 0 ]]; then
        echo -e "${BLUE}Install the pre-push CI gate (full run, fail-closed; chains any existing hook)?${NC}"
        read -rp "Install? (y/n) " -n 1 reply
        echo ""
        [[ "$reply" =~ ^[Yy]$ ]] && install_hook pre-push
        echo -e "${YELLOW}Tip: also 'local-ci.sh --install-hook pre-commit' for a fast per-commit lint.${NC}"
    else
        echo -e "${YELLOW}No local-ci hook found — installing the pre-push CI gate (chains any existing hook, never clobbers).${NC}"
        install_hook pre-push
    fi
}

# Activate the target repo's own venv/.venv if present — never rely on
# whatever's on the caller's global PATH. A tool resolved from a different
# environment than CI's pinned install can silently diverge in behavior
# (e.g. Black's formatting rules changed between major versions) and, worse,
# auto-fix will then "correct" files to a style CI doesn't actually want.
setup_python_env() {
    if [[ -f "venv/bin/activate" ]]; then
        # shellcheck disable=SC1091
        source venv/bin/activate >/dev/null 2>&1
        echo -e "${GREEN}✓ Activated venv${NC} ($(command -v python3))"
    elif [[ -f ".venv/bin/activate" ]]; then
        # shellcheck disable=SC1091
        source .venv/bin/activate >/dev/null 2>&1
        echo -e "${GREEN}✓ Activated .venv${NC} ($(command -v python3))"
    else
        echo -e "${YELLOW}⚠ No venv/.venv found — using PATH tools as-is.${NC}"
    fi
}

# Helper: classify a job by name (heuristic — used only for --lint/--test
# filtering and report grouping, never to decide whether something ran).
classify_job() {
    local job_name="$1"
    if [[ "$job_name" =~ (lint|(^|[^t])ruff|black|shellcheck|prettier|eslint|format|style) ]]; then
        echo "lint"
    elif [[ "$job_name" =~ (test|pytest|jest|vitest|build|spec) ]]; then
        echo "test"
    else
        echo "other"
    fi
}

# Real YAML parser: discover every job's `run:` steps under every
# .github/workflows/*.yml, honoring working-directory (step > job
# defaults.run > workflow defaults.run). Emits one line per step to $1:
#   STATUS|B64(WORKFLOW)|B64(JOB)|B64(STEPNAME)|B64(CMD)|B64(REASON)
# STATUS = RUN | SKIP (CI-only: ${{ }} contexts, secrets, conditions, publish
# and deploy commands, GITHUB_* files, or OS package installs — never run locally).
discover_jobs() {
    local tmpfile="$1"
    local wf_filter="$2"
    python3 - "$tmpfile" "$wf_filter" <<'PYEOF'
import base64, glob, json, os, re, shlex, sys

try:
    import yaml
except ImportError:
    sys.exit(3)

tmpfile, wf_filter = sys.argv[1], sys.argv[2]

CI_ONLY = [
    (re.compile(r'\$\{\{'),               'uses a GitHub Actions ${{ }} context'),
    (re.compile(r'\bsecrets\.'),          'references secrets.'),
    # Everything from here to the GITHUB_* line would act on real systems with the user's own login.
    # ponytail: a deny list, so a deploy hidden in a script or make target is caught only by its name.
    (re.compile(r'\bgh[\s\\]+[a-z-]'),    'calls GitHub with gh'),
    (re.compile(r'\b(git|docker|podman|helm|gem|nuget)\b(?:\\\n|[^\n;|&])*\bpush\b'),
                                          'pushes to a remote'),
    (re.compile(r'\b(terraform|tofu|terragrunt|pulumi)\b(?:\\\n|[^\n;|&])*\b(apply|destroy|up)\b|'
                r'\bhelm\b(?:\\\n|[^\n;|&])*\b(install|upgrade|uninstall|rollback)\b|'
                r'(?:^|[\s;|&(])(aws|gcloud|az|kubectl|ansible-playbook|ssh|scp|rsync)[\s\\]+\S', re.M),
                                          'changes remote systems'),
    (re.compile(r'\bGITHUB_[A-Z_]+'),      'uses a CI-only GITHUB_* variable or file'),
    (re.compile(r'\bsudo\b|\bapt-get\b|\bapt\s+install\b|\byum\s+install\b|\bapk\s+add\b'),
                                          'OS package/setup step'),
]

# Matched against one command at a time, so a test that only names a deploy still runs.
PUBLISHES = re.compile(
    # publish, deploy and upload as words, or as part of deploy_prod and publishToMavenCentral.
    r'(?<![a-z])([Pp]ublish|[Dd]eploy|[Uu]pload)(?![a-z])|(?<=[a-z])(Publish|Deploy|Upload)(?![a-z])|'
    r'\bsemantic-release\b|\brelease\.sh\b|\brelease:(prepare|perform)\b|'
    r'\b(make|cargo|goreleaser|(npm|pnpm|yarn|bun)(\s+run)?)\s+release\b|'
    r'(?<![\w.-])(vercel|netlify|wrangler|flyctl|release-it|gsutil)(?![\w./-])|'
    r'(?<![\w.-])(cdk\b.*\b(deploy|destroy|bootstrap)|skopeo\b.*\b(copy|sync|delete)|'
    r'crane\b.*\b(copy|cp|push|delete|tag|append|mutate)|(serverless|sls)\s+remove|'
    r'fly\s+(launch|secrets|scale|apps|machines?|volumes|postgres|destroy)|'
    r'firebase\s+(hosting|functions|firestore|database|apphosting):)\b')
TEST_RUNNER = re.compile(r'((\w+=\S*|if|then|time|(poetry|uv|pipenv) run) )*'
                         r'(pytest|(python[0-9.]* -m (pytest|unittest))|(npm|pnpm|yarn|bun)( run)? test|'
                         r'(go|cargo) test|jest|vitest)( |$)')
# No quote, substitution, operator, redirect or comment: the line can only be that one command.
PLAIN = re.compile(r'[\w./:=@,+ -]*', re.ASCII)

def publishes(cmd):
    """True if any command in the step publishes or deploys. When in doubt, True."""
    if '\\' in cmd:  # escapes and continuations change where a command ends, so no exemption
        return bool(PUBLISHES.search(cmd.replace('\\\n', ' ')))
    return any(PUBLISHES.search(line) and not (PLAIN.fullmatch(line) and TEST_RUNNER.match(line))
               for line in map(str.strip, cmd.split('\n')))

# Setup actions that check nothing, so skipping them leaves nothing unverified.
PLUMBING = re.compile(r'(actions/checkout|[^/]+/setup-[^/@]+)@')

# `if:` values that do not depend on the event, branch or an earlier failure.
ALWAYS_RUNS = re.compile(r'(true|always\(\)|success\(\)|!\s*cancelled\(\))', re.I)

def conditional(scope):
    cond = re.sub(r'^\$\{\{|\}\}$', '', str(scope.get('if', 'true')).strip()).strip()
    return not ALWAYS_RUNS.fullmatch(cond)

def runs_on_push(doc):
    """False when only a tag, release, schedule or manual run starts the workflow."""
    on = doc.get('on', doc.get(True))  # YAML 1.1 reads a bare `on` as True
    if on is None:
        return True
    names = {on} if isinstance(on, str) else set(on)
    if names & {'pull_request', 'pull_request_target', 'merge_group', 'workflow_call'}:
        return True
    push = on.get('push') if isinstance(on, dict) else None
    tags_only = isinstance(push, dict) and 'tags' in push and not {'branches', 'branches-ignore'} & set(push)
    return 'push' in names and not tags_only

def shell_of(doc, job, step):
    """The shell: a step names, or None for GitHub's default."""
    for value in (step.get('shell'), *(((scope.get('defaults') or {}).get('run') or {}).get('shell') for scope in (job, doc))):
        if value:
            return str(value)
    return None

def classify(cmd, doc, job, step, wd):
    if not runs_on_push(doc):
        return 'SKIP', 'workflow does not run on a push or pull request'
    if conditional(job) or conditional(step):
        return 'SKIP', 'has an if: condition'
    if job.get('environment'):
        return 'SKIP', 'job uses a deployment environment'
    if '${{' in str(step.get('env')) + str(wd):
        return 'SKIP', 'env or working-directory uses a GitHub Actions ${{ }} context'
    if re.search(r'\bsecrets\b|\bgithub\.token\b', str(job.get('env')) + str(doc.get('env'))):
        return 'SKIP', 'env holds a secret'
    for pat, reason in CI_ONLY:
        if pat.search(cmd):
            return 'SKIP', reason
    if publishes(cmd):
        return 'SKIP', 'publishes or deploys'
    if shell_of(doc, job, step) not in (None, 'bash', 'sh'):
        return 'SKIP', 'shell is not plain bash or sh'
    # Applying env: can turn a harmless command into a deploy, and dropping it can too.
    if any(scope.get('env') not in (None, {}) for scope in (doc, job, step)):
        return 'SKIP', 'step has env, which ci-local does not apply'
    return 'RUN', ''

def allowed_to_fail(job, step):
    """'job', 'step' or ''. Only a literal true counts; an expression is unknown, so it blocks."""
    for name, scope in (('job', job), ('step', step)):
        if str(scope.get('continue-on-error')).lower() == 'true':
            return name
    return ''

def workdir(doc, job, step):
    for scope in (step, job, doc):
        if isinstance(scope, dict):
            wd = scope.get('working-directory')
            if not wd:
                run = (scope.get('defaults') or {}).get('run') or {}
                wd = run.get('working-directory')
            if wd:
                return str(wd)
    return None

def b64(s):
    return base64.b64encode(str(s).encode()).decode()

# Parse CI's pinned tool versions — the authoritative versions we must match
# before we're allowed to auto-fix. Sources: inline `pip install X==Y`,
# requirements and constraints files (`-r` / `-c`), `poetry.lock` when CI runs
# `poetry install`, `uv.lock` when CI runs `uv sync`, and exact `==` pins in
# `pyproject.toml` when CI installs the project itself. Regex, not tomllib, so
# this runs on Python 3.9.
PIN_RE = re.compile(r'([A-Za-z0-9_.\-]+)==([0-9][A-Za-z0-9_.\-]*)')
LOCK_RE = re.compile(r'\[\[package\]\]\s*\nname\s*=\s*"([^"]+)"\s*\nversion\s*=\s*"([^"]+)"')
POETRY_EXACT_RE = re.compile(r'^\s*([A-Za-z0-9_.\-]+)\s*=\s*"(?:==)?([0-9][A-Za-z0-9_.\-]*)"\s*$', re.M)

def read_file(rel, wd):
    for cand in ([os.path.join(wd, rel)] if wd else []) + [rel]:
        try:
            with open(cand) as rf:
                return rf.read()
        except OSError:
            continue
    return ''

def add_pin(pins, name, ver):
    pins.setdefault(name, set()).add(ver)

def extract_pins(cmd, wd, pins):
    # `npm ci` installs package-lock.json exactly, so its versions are CI's pins.
    if re.search(r'\bnpm\s+ci\b', cmd):
        try:
            pkgs = json.loads(read_file('package-lock.json', wd)).get('packages', {})
        except ValueError:
            pkgs = {}
        for tool in ('prettier', 'eslint'):
            ver = pkgs.get('node_modules/' + tool, {}).get('version')
            if ver:
                add_pin(pins, tool, ver)
    if 'install' not in cmd and 'sync' not in cmd:
        return
    if not re.search(r'\b(pip|uv|poetry)\b', cmd):
        return
    for m in PIN_RE.finditer(cmd):
        add_pin(pins, m.group(1).lower(), m.group(2))
    for m in re.finditer(r'-[rc]\s+(\S+)', cmd):
        for line in read_file(m.group(1), wd).splitlines():
            rm = PIN_RE.match(line.split('#', 1)[0].strip())
            if rm:
                add_pin(pins, rm.group(1).lower(), rm.group(2))
    lock = ('poetry.lock' if re.search(r'\bpoetry\s+install\b', cmd)
            else 'uv.lock' if re.search(r'\buv\s+sync\b', cmd) else None)
    if lock:
        for name, ver in LOCK_RE.findall(read_file(lock, wd)):
            add_pin(pins, name.lower(), ver)
    if lock or re.search(r'install\s.*(?<![\w/])\.(\[[^\]]*\])?(\s|$)', cmd):
        text = read_file('pyproject.toml', wd)
        for m in re.finditer(r'"([^"]+)"', text):
            pm = PIN_RE.fullmatch(m.group(1).replace(' ', ''))
            if pm:
                add_pin(pins, pm.group(1).lower(), pm.group(2))
        for name, ver in POETRY_EXACT_RE.findall(text):
            if name not in ('version', 'python'):
                add_pin(pins, name.lower(), ver)

files = sorted(set(glob.glob('.github/workflows/*.yml') +
                   glob.glob('.github/workflows/*.yaml')))
if wf_filter:
    files = [f for f in files if wf_filter in f]

pins = {}
unreadable = False
with open(tmpfile, 'w') as out:
    for wf in files:
        try:
            with open(wf) as f:
                doc = yaml.safe_load(f)
        except Exception as e:
            print(f'cannot parse {wf}: {e}', file=sys.stderr)
            unreadable = True
            continue
        if not isinstance(doc, dict) or 'jobs' not in doc:
            continue
        wf_name = os.path.basename(wf)
        for job_name, job in doc['jobs'].items():
            if not isinstance(job, dict):
                continue
            run_step_idx = 0
            # A job without steps calls a reusable workflow through its own `uses:`.
            for step in job.get('steps') or [job]:
                if not isinstance(step, dict):
                    continue
                uses = str(step.get('uses') or '')
                if uses and not PLUMBING.match(uses):
                    reason = f'action {uses.split("@")[0]}: CI-only, unverified'
                    out.write(f'SKIP|{b64(wf_name)}|{b64(job_name)}|{b64(step.get("name") or uses)}||{b64(reason)}\n')
                if 'run' not in step:
                    continue
                run_step_idx += 1
                # Unnamed steps fall back to the job name, which collides
                # when a job has multiple unnamed run: steps (e.g. npm ci /
                # npx tsc / npm run lint all named "build") — number them so
                # a failure can be pinned to the actual step that failed.
                step_name = step.get('name') or f'{job_name} (step {run_step_idx})'
                raw_cmd = str(step['run']).strip()
                wd = workdir(doc, job, step)
                extract_pins(raw_cmd, wd, pins)
                status, reason = classify(raw_cmd, doc, job, step, wd)
                cmd = raw_cmd
                if wd and wd != '.':
                    cmd = f'cd {shlex.quote(wd)} || exit 1\n{cmd}'
                pipefail = '1' if shell_of(doc, job, step) == 'bash' else ''
                out.write(f'{status}|{b64(wf_name)}|{b64(job_name)}|{b64(step_name)}|{b64(cmd)}|{b64(reason)}|'
                          f'{allowed_to_fail(job, step)}|{pipefail}\n')
    # Conflicting pins mean no single version is CI's, so the tool counts as unpinned.
    for name, vers in pins.items():
        if len(vers) == 1:
            out.write(f'PIN|{b64(name)}|{b64(min(vers))}\n')
if unreadable:
    sys.exit(4)
PYEOF
}

# Run a step's command as GitHub does: -e, plus pipefail for `shell: bash`.
step_bash() {
    # shellcheck disable=SC2086  # two words or none
    bash ${STEP_PIPEFAIL:+-o pipefail} -ec "$1" </dev/null
}

# Attempt auto-fixes for common tools, then re-run to confirm. The safety
# gate is tool_can_autofix(): we only ever write to source files with a tool
# whose version is *verified* against CI's pin (either synced, or the local
# version already equals the pin). Auto-fixing with an unverified version can
# silently apply a formatting style CI doesn't want and corrupt correct files.
attempt_fix() {
    local job_name="$1" command="$2" line tool tools="" fix="" body
    while IFS= read -r line; do
        tool="${line%% *}"
        if [[ "$tool" == "cd" ]]; then
            fix+="$line || exit 1"$'\n'
            continue
        fi
        if ! tool_can_autofix "$tool"; then
            echo -e "  ${YELLOW}Auto-fix skipped ($tool): version not verified against CI's pin — report-only.${NC}"
            echo -e "  ${YELLOW}  Re-run with --sync to build CI's pinned toolchain and enable fixes.${NC}"
            return 1
        fi
        [[ "$line" == "ruff check "* ]] && line="ruff check --fix ${line#ruff check }"
        fix+=$(echo "$line" | sed -E 's/ --(check|diff|no-fix)//g')$'\n'
        [[ "$tools" == *"$tool"* ]] || tools="${tools:+$tools, }$tool"
    done < <(formatter_commands "$command")
    [[ -z "$tools" ]] && { attempt_js_fix "$job_name" "$command"; return; }

    # Extraction is textual, so refuse anything where the text and what the shell
    # runs can differ: subshells, loops, conditionals, comments, variables, heredocs.
    # Simple quoted strings are fine.
    body="${command//\\$'\n'/ }"; body="${body// || exit 1/}"; body="${body//&&/}"
    body=$(echo "$body" | sed -E "s/'[^';&|\$\`]*'//g; s/\"[^\";&|\$\`]*\"//g")
    if [[ "$body" =~ [^[:alnum:][:space:]_./,=:@%+*~-] ||
          "$body" =~ (^|[[:space:]])(pushd|if|for|while|until|case)[[:space:]] ]]; then
        echo -e "  ${YELLOW}Auto-fix skipped ($tools): step is not a list of plain commands.${NC}"
        return 1
    fi

    echo "  Attempting auto-fix with $tools (CI-matched)..."
    (eval "$fix") >/dev/null 2>&1
    if step_bash "$command" >/dev/null 2>&1; then
        echo -e "  ${GREEN}✓ $tools auto-fixed files${NC}"
        FIXED_JOBS+=("$job_name ($tools)")
        PASSED_JOBS+=("$job_name")
        return 0
    fi
    return 1
}

# prettier/eslint. CI's version is package-lock.json's (read at `npm ci`); the
# local one is what this job's own `npm ci` step just put in node_modules. Fix by
# re-running the step's own command in write mode, so scope matches CI exactly.
attempt_js_fix() {
    local job_name="$1" command="$2" cd_line="" body tool="" pin lv fix
    body="$command"
    if [[ "$command" == "cd "* ]]; then
        cd_line="${command%%$'\n'*}"
        body="${command#*$'\n'}"
    fi
    if [[ "$body" =~ ^npm\ run\ ([A-Za-z0-9:_-]+)$ ]]; then
        body=$(eval "$cd_line"; node -p "require('./package.json').scripts['${BASH_REMATCH[1]}'] || ''" 2>/dev/null)
    fi
    [[ "$body" == *prettier* ]] && tool="prettier"
    [[ "$body" == *eslint* ]] && tool="eslint"
    [[ -z "$tool" ]] && return 1
    # Only a single plain command can be safely turned into its fix form.
    if [[ "$body" == *$'\n'* || "$body" =~ [\;\|\&] ]]; then
        echo -e "  ${YELLOW}Auto-fix skipped ($tool): step is not a single command.${NC}"
        return 1
    fi

    pin=$(pin_for_tool "$tool")
    lv=$(eval "$cd_line"; node -p "require('./node_modules/$tool/package.json').version" 2>/dev/null)
    if [[ -z "$pin" || "$lv" != "$pin" ]]; then
        echo -e "  ${YELLOW}Auto-fix skipped ($tool): local ${lv:-not installed} vs CI lockfile ${pin:-unpinned} (needs npm ci in CI) — report-only.${NC}"
        return 1
    fi

    if [[ "$tool" == "eslint" ]]; then
        fix="$body --fix"
    else
        fix=$(echo "$body" | sed -E 's/(^|[[:space:]])(--check|-c|--list-different|-l)([[:space:]]|$)/\1--write\3/')
        [[ "$fix" == "$body" ]] && return 1
    fi
    echo "  Attempting auto-fix with $tool $lv (CI-matched): $fix"
    if (eval "$cd_line"; PATH="$PWD/node_modules/.bin:$PATH"; eval "$fix") </dev/null >/dev/null 2>&1 \
        && step_bash "$command" >/dev/null 2>&1; then
        echo -e "  ${GREEN}✓ $tool auto-fixed files${NC}"
        FIXED_JOBS+=("$job_name ($tool)")
        PASSED_JOBS+=("$job_name")
        return 0
    fi
    return 1
}

# Checksum every file git does not ignore, to see what a fixer really changed.
file_sums() {
    git ls-files -z --cached --others --exclude-standard | xargs -0 cksum -- 2>/dev/null
}

# Run one step and record the outcome. Trusts the exit code — no output
# heuristics. $3 is non-empty when CI's continue-on-error allows it to fail.
run_job() {
    local job_name="$1"
    local command="$2"
    local allowed="${3:-}"

    echo -e "${BLUE}Running: $job_name...${NC}"
    RAN_ANY=true

    local output exit_code=0
    output=$(step_bash "$command" 2>&1) || exit_code=$?

    if [[ $exit_code -eq 0 ]]; then
        echo -e "${GREEN}✓ PASS${NC}"
        PASSED_JOBS+=("$job_name")
        return 0
    fi

    if [[ -n "$allowed" ]]; then
        echo -e "${YELLOW}✗ FAILED, allowed by continue-on-error${NC} (exit $exit_code)"
        echo "$output" | head -20
        ALLOWED_FAILURES+=("$job_name")
        return 1
    fi

    # Distinguish a broken local toolchain (exit 127: missing command or shim)
    # from an actual lint/test failure — the fix is different (install the
    # tool), and it shouldn't be reported or auto-fixed as if code is wrong.
    # Only the exit code counts: a failing test may print "command not found".
    # The one exception blocks more: bash or dash naming a missing path is a broken script, not a missing tool.
    if [[ $exit_code -eq 127 ]] &&
        ! grep -qE '^[^ ]+: ((line )?[0-9]+: )?[^ :]*/[^:]*: (No such file or directory|not found)$' <<< "$output"; then
        echo -e "${RED}✗ TOOLCHAIN ISSUE${NC} (not a code failure — a required tool is missing or misconfigured)"
        echo "$output" | head -10
        FAILED_JOBS+=("$job_name (toolchain)")
        [[ "$STRICT" == true ]] && HARD_FAILURES=$((HARD_FAILURES + 1))
        return 1
    fi

    echo -e "${RED}✗ FAIL${NC} (exit $exit_code)"
    echo "$output" | head -20

    # Try auto-fix first; only record a hard failure if it doesn't resolve.
    # (The old code added to FAILED_JOBS up front then blanked the slot on a
    # successful fix, leaving an empty element that inflated the failed count.)
    local before="" fix_rc=0
    [[ "$GATE" == true ]] && before=$(file_sums)
    if [[ "$REPORT_ONLY" == true ]]; then fix_rc=1; else attempt_fix "$job_name" "$command" || fix_rc=$?; fi
    if [[ "$GATE" == true ]]; then
        GATE_FIXED_FILES+=$(diff <(echo "$before") <(file_sums) | sed -nE 's/^> [0-9]+ [0-9]+ /  - /p')$'\n'
    fi
    [[ $fix_rc -eq 0 ]] && return 0

    FAILED_JOBS+=("$job_name")
    HARD_FAILURES=$((HARD_FAILURES + 1))  # a genuine check failure — gates a push
    # bash quirk: `if cond; then body; fi` with a false condition and no else
    # returns 0, not the condition's exit status — so this needs an explicit
    # failure return, or callers checking run_job's exit code (the stop-on-
    # first-failure logic in main()) would see a false "success".
    return 1
}

generate_report() {
    echo ""
    echo -e "${BLUE}=== Summary ===${NC}"

    if [[ "$RAN_ANY" != true ]]; then
        echo -e "${YELLOW}0 steps executed: nothing was verified${NC} (${#SKIPPED_JOBS[@]} step(s) skipped; check those in CI)"
        echo ""
        return
    fi

    local passed=${#PASSED_JOBS[@]}
    local failed=${#FAILED_JOBS[@]}
    local fixed=${#FIXED_JOBS[@]}
    local skipped=${#SKIPPED_JOBS[@]}
    local skipped_after_failure=${#SKIPPED_AFTER_FAILURE[@]}
    local allowed=${#ALLOWED_FAILURES[@]}

    echo "Ran: $((passed + failed + allowed)) executed, $passed passed, $failed failed, $skipped skipped (CI-only), $skipped_after_failure skipped (job already failed)"

    if [[ $allowed -gt 0 ]]; then
        echo -e "${YELLOW}$allowed failed but allowed (continue-on-error):${NC}"
        for job in "${ALLOWED_FAILURES[@]}"; do echo "  - $job"; done
    fi

    if [[ $fixed -gt 0 ]]; then
        echo -e "${YELLOW}Auto-fixed: $fixed job(s)${NC}"
        for job in "${FIXED_JOBS[@]}"; do echo "  - $job"; done
    fi

    if [[ $failed -gt 0 ]]; then
        echo -e "${RED}Manual attention needed: $failed job(s)${NC}"
        for job in "${FAILED_JOBS[@]}"; do
            [[ -z "$job" ]] && continue
            echo "  - $job"
        done
    fi

    if [[ $skipped_after_failure -gt 0 ]]; then
        echo -e "${YELLOW}Not run — job already failed at an earlier step: $skipped_after_failure step(s)${NC}"
        for job in "${SKIPPED_AFTER_FAILURE[@]}"; do echo "  - $job"; done
    fi

    if [[ $failed -eq 0 && $allowed -eq 0 ]]; then
        echo -e "${GREEN}✅ All executed steps passed.${NC} ($skipped CI-only step(s) skipped — verify those in CI)"
    elif [[ $failed -gt 0 ]]; then
        echo -e "${YELLOW}⚠️  $failed issue(s) require manual review.${NC}"
    fi
    echo ""
}

main() {
    if [[ "$INSTALL_HOOK_ONLY" == true ]]; then
        if [[ "$NO_HOOK" == true ]]; then
            echo -e "${RED}✗ no hook installed: --no-hook overrides --install-hook${NC}"
            exit 1
        fi
        install_hook "$INSTALL_HOOK_SLOT" || exit 1
        return 0
    fi

    echo -e "${BLUE}=== GitHub Actions — Local Run ===${NC}"
    echo ""

    shopt -s nullglob
    local wf_files=(.github/workflows/*.yml .github/workflows/*.yaml)
    shopt -u nullglob
    if [[ ${#wf_files[@]} -eq 0 ]]; then
        echo "No .github/workflows/ files found"
        exit 0
    fi

    if ! command -v python3 >/dev/null 2>&1; then
        echo -e "${RED}✗ python3 not found — cannot parse workflows${NC}"
        exit 1
    fi

    setup_python_env
    echo ""

    TMPFILE=$(mktemp "${TMPDIR:-/tmp}/gal_jobs.XXXXXX")
    trap 'rm -f "$TMPFILE"' EXIT

    discover_jobs "$TMPFILE" "$WORKFLOW_FILTER"
    local parse_rc=$?
    if [[ $parse_rc -eq 3 ]]; then
        echo -e "${RED}✗ PyYAML not installed — cannot parse workflows${NC}"
        local venv=.venv
        [[ -f venv/bin/activate ]] && venv=venv
        echo "   Install it in this repo's virtual environment, which local-ci activates:"
        echo "   python3 -m venv $venv && $venv/bin/pip install pyyaml"
        exit 1
    elif [[ $parse_rc -ne 0 ]]; then
        echo -e "${RED}✗ could not parse every workflow, so nothing was checked${NC}"
        exit 1
    fi

    if [[ ! -s "$TMPFILE" ]]; then
        echo "No run: steps found in any workflow"
        exit 0
    fi

    # Build a printable job list, applying --lint/--test filtering by job name.
    declare -a DISPLAY_LINES=()
    declare -a RUNNABLE=()  # index-parallel: "job_key|display_name|b64cmd"
    declare -a RUN_ALLOWED=() RUN_PIPEFAIL=()  # same index: continue-on-error, shell: bash
    while IFS='|' read -r status b64wf b64job b64step b64cmd b64reason allowed pipefail; do
        [[ -z "$status" ]] && continue

        # PIN lines carry CI's pinned tool versions: PIN|b64(tool)|b64(version).
        if [[ "$status" == "PIN" ]]; then
            PIN_TOOLS+=("$(echo "$b64wf" | base64 -d)")
            PIN_VERS+=("$(echo "$b64job" | base64 -d)")
            continue
        fi

        local job step wf class job_key
        job=$(echo "$b64job" | base64 -d)
        step=$(echo "$b64step" | base64 -d)
        wf=$(echo "$b64wf" | base64 -d)
        class=$(classify_job "$job")
        job_key="${wf}::${job}"

        if [[ "$JOB_TYPE" != "all" && "$JOB_TYPE" != "$class" ]]; then
            continue
        fi

        if [[ "$status" == "SKIP" ]]; then
            local reason
            reason=$(echo "$b64reason" | base64 -d)
            DISPLAY_LINES+=("SKIP|$reason|$wf › $job › $step")
            SKIPPED_JOBS+=("$wf › $job › $step")
            continue
        fi

        DISPLAY_LINES+=("RUN||$wf › $job › $step")
        RUNNABLE+=("${job_key}|${wf} › ${job} › ${step}|${b64cmd}")
        RUN_ALLOWED+=("$allowed")
        RUN_PIPEFAIL+=("$pipefail")
    done < "$TMPFILE"

    echo -e "${BLUE}=== Discovered ===${NC}"
    if [[ ${#DISPLAY_LINES[@]} -gt 0 ]]; then
        for line in "${DISPLAY_LINES[@]}"; do
            IFS='|' read -r st reason name <<< "$line"  # name last: it may contain |
            if [[ "$st" == "SKIP" ]]; then
                echo -e "  ${YELLOW}skip${NC}  $name  ($reason)"
            else
                echo -e "  ${GREEN}run${NC}   $name"
            fi
        done
    fi
    echo ""
    echo "Runnable: ${#RUNNABLE[@]}   Skipped (CI-only): ${#SKIPPED_JOBS[@]}"
    echo ""

    if [[ "$LIST_ONLY" == true || "$DRY_RUN" == true ]]; then
        [[ "$DRY_RUN" == true ]] && echo -e "${YELLOW}Dry-run: not executing${NC}"
        exit 0
    fi

    if [[ ${#RUNNABLE[@]} -eq 0 ]]; then
        generate_report
        maybe_install_hook
        exit 0
    fi

    # If asked, build CI's pinned toolchain first (upgrades mismatched tools
    # to "faithful" so auto-fix becomes safe). Falls back to report-only on
    # any failure. Then show, per fixable tool, whether we match CI.
    if [[ "$SYNC_REQUESTED" == true ]]; then
        build_sync_env || true
    fi
    print_toolchain_section

    # Steps run as in CI, and their `git config --global` writes go to a throwaway file
    # that includes the real config, so identity and URL rules still apply.
    export CI=true
    GLOBAL_TMP=$(mktemp "${TMPDIR:-/tmp}/gal_gitconfig.XXXXXX") || exit 1
    trap 'rm -f "$TMPFILE" "$GLOBAL_TMP"' EXIT
    local cfg
    local real_cfgs=("${XDG_CONFIG_HOME:-$HOME/.config}/git/config" "$HOME/.gitconfig")
    [[ -n "${GIT_CONFIG_GLOBAL+set}" ]] && real_cfgs=("$GIT_CONFIG_GLOBAL")
    for cfg in "${real_cfgs[@]}"; do
        [[ -f "$cfg" ]] || continue
        [[ "$cfg" == /* ]] || cfg="$PWD/$cfg"
        git config --file "$GLOBAL_TMP" --add include.path "$cfg" || exit 1
    done
    export GIT_CONFIG_GLOBAL="$GLOBAL_TMP"
    # git older than 2.32 ignores GIT_CONFIG_GLOBAL: run nothing rather than risk the real file.
    if command -v git >/dev/null 2>&1; then
        git config --file "$GLOBAL_TMP" localci.isolated yes
        if [[ "$(git config --global --get localci.isolated 2>/dev/null)" != yes ]]; then
            echo -e "${RED}✗ this git cannot isolate 'git config --global' (needs 2.32 or later), so nothing was run${NC}"
            exit 1
        fi
    fi

    local i
    for i in "${!RUNNABLE[@]}"; do
        local entry="${RUNNABLE[$i]}"
        local job_key rest name b64cmd cmd
        job_key="${entry%%|*}"
        rest="${entry#*|}"
        name="${rest%|*}"  # a step name may contain |
        b64cmd="${rest##*|}"

        # Real CI stops a job at its first failed step — later steps never
        # run, so a stale local node_modules/venv/etc. can't make them look
        # like they passed. Mirror that instead of running every step
        # unconditionally regardless of an earlier failure in the same job.
        if job_has_failed "$job_key"; then
            echo -e "${YELLOW}Skipping: $name${NC} (earlier step in this job already failed)"
            SKIPPED_AFTER_FAILURE+=("$name")
            continue
        fi

        cmd=$(echo "$b64cmd" | base64 -d)
        STEP_PIPEFAIL="${RUN_PIPEFAIL[$i]}"
        # A step allowed to fail does not stop its job; a job allowed to fail still stops.
        if ! run_job "$name" "$cmd" "${RUN_ALLOWED[$i]}" && [[ "${RUN_ALLOWED[$i]}" != step ]]; then
            FAILED_JOB_KEYS+=("$job_key")
        fi
    done

    generate_report
    # Don't offer to install a hook when we ARE running as one (--gate).
    [[ "$GATE" == true ]] || maybe_install_hook
}

main "$@"

# Default: always exit 0 — a normal/informational run never breaks your shell.
# With --gate (used by the fail-closed pre-push hook), exit non-zero on a
# genuine check failure so the push is blocked. Local toolchain gaps (a tool
# CI has that you don't) are NOT counted as hard failures — they shouldn't
# block a push CI would pass; they're reported for you to install the tool.
# --strict counts them too (a missing tool blocks the push).
if [[ "$GATE" == true && "$HARD_FAILURES" -gt 0 ]]; then
    echo -e "${RED}VALIDATION FAILED: push blocked${NC} ($HARD_FAILURES failure(s))"
fi
GATE_FIXED_FILES=$(echo "$GATE_FIXED_FILES" | sed '/^$/d' | sort -u)
if [[ -n "$GATE_FIXED_FILES" ]]; then
    echo -e "${RED}PUSH BLOCKED: auto-fix changed files, and the fix is not in your commit:${NC}"
    echo "$GATE_FIXED_FILES"
    echo "Review and commit these files, then push again."
    exit 1
fi
[[ "$GATE" == true && "$HARD_FAILURES" -gt 0 ]] && exit 1
exit 0
