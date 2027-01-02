#!/usr/bin/env bash
# test-ci-local-fix.sh — local-ci.sh runs the fixer that matches the failed step, and nothing else.
# Stub tools log their arguments and fail while checking until something has been written.
set -euo pipefail
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE  # inside a hook these point at the real repo
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

SCRIPT="${1:-$(cd "$(dirname "$0")/.." && pwd)/clusters/07-devops/ci-local/local-ci.sh}"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT
mkdir -p "${TMP}/bin"

printf '#!/bin/sh\nexit 0\n' > "${TMP}/bin/pip"
cat > "${TMP}/bin/ruff" <<'STUB'
#!/bin/sh
tool=$(basename "$0")
[ "$1" = "--version" ] && { echo "$tool 1.2.3"; exit 0; }
case " $* " in
    *" broken "*) exit 1 ;;
    *" --check "*) [ -e "$LOG" ]; exit ;;
    " check "*) case " $* " in *" --fix "*) ;; *) [ -e "$LOG" ]; exit ;; esac ;;
esac
echo "$(basename "$PWD"): $tool $*" >> "$LOG"
STUB
cp "${TMP}/bin/ruff" "${TMP}/bin/black"
cp "${TMP}/bin/pip" "${TMP}/bin/gh"
chmod +x "${TMP}/bin/"*

failed=0
# check NAME EXPECTED_WRITES PINS STEP [WORKING_DIRECTORY]
check() {
    local repo="${TMP}/repo" got
    rm -rf "${repo}" "${TMP}/log"
    mkdir -p "${repo}/.github/workflows" "${repo}/sub"
    STEP="$4" PINS="$3" WD="${5:-.}" python3 -c '
import json, os
steps = [{"run": "pip install " + os.environ["PINS"]},
         {"run": os.environ["STEP"], "working-directory": os.environ["WD"]}]
print(json.dumps({"jobs": {"lint": {"steps": steps}}}))' > "${repo}/.github/workflows/ci.yml"
    (cd "${repo}" && LOG="${TMP}/log" PATH="${TMP}/bin:${PATH}" /bin/bash "${SCRIPT}" --no-hook) > "${TMP}/out" 2>&1
    grep -q "=== Summary ===" "${TMP}/out" || { cat "${TMP}/out"; exit 1; }
    got="$(cat "${TMP}/log" 2>/dev/null || true)"
    if [[ "${got}" == "$2" ]]; then
        echo "ok: $1"
    else
        printf 'FAIL: %s\n  expected: %s\n  got:      %s\n' "$1" "$2" "${got}"
        failed=1
    fi
}

PINNED="black==1.2.3 ruff==1.2.3"
check "black"               "repo: black src"            "${PINNED}" "black --check src"
check "ruff check"          "repo: ruff check --fix ."   "${PINNED}" "ruff check ."
check "ruff format"         "repo: ruff format ."        "${PINNED}" "ruff format --check ."
check "launcher prefix"     "repo: ruff format ."        "${PINNED}" "${TMP}/bin/ruff format --check ."
check "working-directory"   "sub: ruff format ."         "${PINNED}" "ruff format --check ." sub
check "cd inside the step"  "sub: black ."               "${PINNED}" "cd sub && black --check ."
check "line continuation"   "repo: black src"            "${PINNED}" $'black --check \\\n  src'
check "mixed step"          $'repo: black .\nrepo: ruff format .' "${PINNED}" $'black --check .\nruff format --check .'
check "trufflehog"          ""                           "${PINNED}" "echo trufflehog; false"
check "failed install"      ""                           "${PINNED}" "pip install ruff black; false"
check "unpinned"            ""                           "ruff"      "ruff format --check ."
check "wrong version"       ""                           "ruff==9.9" "ruff format --check ."
check "quoted setting"      'repo: ruff format --config include=["*.py"] .' "${PINNED}" "ruff format --check --config 'include=[\"*.py\"]' ."
check "subshell cd"         ""                           "${PINNED}" "(cd sub && black --check . && echo ok)"
check "comment"             ""                           "${PINNED}" $'# off; black --check legacy\nblack --check src'
check "text in a string"    ""                           "${PINNED}" 'black --check src || { echo "try; black . ; then commit"; exit 1; }'
check "multi-line string"   ""                           "${PINNED}" $'black --check src\necho "\nblack legacy\n"'
check "variable"            ""                           "${PINNED}" $'SRC=sub\nblack --check $SRC'

# These would act on the real repo with the user's own login. The ruff call shows whether the step ran.
check "gh issue create"     ""                           "${PINNED}" $'gh issue create --title x || true\nruff format .'
check "gh in a substitution" ""                          "${PINNED}" $'n=$(gh issue list || true)\nruff format .'
check "gh with flags first" ""                           "${PINNED}" $'gh -R o/r pr comment 1 || true\nruff format .'
check "gh continuation"     ""                           "${PINNED}" $'gh \\\n  issue create || true\nruff format .'
check "git push"            ""                           "${PINNED}" $'git -C . push origin HEAD || true\nruff format .'
for cmd in "npm publish" "twine upload dist/*" "docker push x/y" "docker buildx build --push ." "terraform apply -auto-approve" \
           "kubectl apply -f x.yml" "aws s3 sync . s3://x" "./deploy.sh" "npm run release"; do
    check "${cmd}"          ""                           "${PINNED}" "true || ${cmd}"$'\nruff format .'
done
check "build commands still run" "repo: ruff format ."   "${PINNED}" $'true || cargo build --release\ntrue || terraform validate\nruff format .'
check "other steps still run" "repo: ruff format ."      "${PINNED}" $'echo "high enough"; git status || true\nruff format .'

# listed STATUS STEP...: how --list classes each step. Nothing is run.
listed() {
    local want="$1" cmd; shift
    for cmd in "$@"; do
        STEP="${cmd}" python3 -c 'import json, os; print(json.dumps({"jobs": {"a": {"steps": [{"name": "s", "run": os.environ["STEP"]}]}}}))' \
            > "${TMP}/repo/.github/workflows/ci.yml"
        (cd "${TMP}/repo" && /bin/bash "${SCRIPT}" --list --no-hook) > "${TMP}/out" 2>&1
        # The status word is wrapped in colour codes.
        if grep -Eq "${want}.{0,8} +ci\.yml" "${TMP}/out"; then echo "ok: ${want}: ${cmd}"
        else echo "FAIL: expected ${want}: ${cmd}"; failed=1; fi
    done
}
# shellcheck disable=SC2016  # the steps are literal text
{
listed skip "./deploy_prod.sh" "make deploy_prod" "./gradlew publishToMavenCentral" "npx vercel --prod" \
    "npx release-it --ci" "mvn release:perform" "gsutil cp a gs://b" "skopeo copy a b" "crane copy a b" \
    "cdk destroy --force" "cdk deploy" "netlify deploy" "npx wrangler deploy" "flyctl deploy" "fly launch" \
    "firebase functions:delete f" "sls remove" "twine upload dist/*" "mvn deploy" \
    "npm publish --dry-run" 'bash -c "npm run deploy"' "bash -c 'pytest && ./deploy.sh'" \
    "pytest && ./deploy.sh" $'pytest\n./deploy.sh' $'pytest # it\'s\n./deploy.sh # that\'s' \
    'echo ${#x} && ./deploy.sh' 'pytest "$(./deploy.sh)"' "npm test; npm run deploy" "make test deploy" \
    $'pytest && \\\n  ./deploy.sh' $'echo "\npytest; ./deploy.sh\n"' \
    $'# build first \\\n./deploy.sh' $'pytest tests # fast ones \\\n./deploy.sh' $'pytest -k foo\\\\\n./deploy.sh' \
    "MSG='after pytest' ./deploy.sh" 'pytest;>log ./deploy.sh' 'pytest &&>log ./deploy.sh' 'pytest ${ ./deploy.sh; }' \
    "pytest \$'\\'' ; ./deploy.sh #'" 'npm test -- --grep "upload files"' "# deploy comes later" \
    "cd app && python3 -m pytest tests/upload 2>&1 | tee log" "pytest tests/upload > out.log"
listed run "pytest tests/upload" "npm test -- --grep upload" "pytest tests/test_deploy.py" \
    "python -m unittest tests.test_publish" $'cd app\nCI=1 poetry run pytest tests/upload' \
    "cdk synth" "twine check dist/*" "eslint netlify/functions"
}

# scoped NAME EXPECTED_WRITES WORKFLOW: conditions, secrets and triggers outside the run: text.
scoped() {
    local got
    rm -f "${TMP}/log"
    echo "$3" > "${TMP}/repo/.github/workflows/ci.yml"
    (cd "${TMP}/repo" && LOG="${TMP}/log" PATH="${TMP}/bin:${PATH}" /bin/bash "${SCRIPT}" --no-hook) > "${TMP}/out" 2>&1
    got="$(cat "${TMP}/log" 2>/dev/null || true)"
    if [[ "${got}" == "$2" ]]; then echo "ok: $1"; else echo "FAIL: $1 (ran: ${got})"; failed=1; fi
}
RAN="repo: ruff format ."
# shellcheck disable=SC2016  # ${{ }} is GitHub's syntax, not the shell's
{
scoped "step if"             ""       '{jobs: {a: {steps: [{run: ruff format ., if: "github.ref == 1"}]}}}'
scoped "step if failure()"   ""       '{jobs: {a: {steps: [{run: ruff format ., if: "failure()"}]}}}'
scoped "step if !cancelled()" "${RAN}" '{jobs: {a: {steps: [{run: ruff format ., if: "${{ !cancelled() }}"}]}}}'
scoped "job if"              ""       '{jobs: {a: {if: "github.ref == 1", steps: [{run: ruff format .}]}}}'
scoped "job environment"     ""       '{jobs: {a: {environment: production, steps: [{run: ruff format .}]}}}'
scoped "step env secret"     ""       '{jobs: {a: {steps: [{run: ruff format ., env: {T: "${{ secrets.T }}"}}]}}}'
scoped "job env secret"      ""       '{jobs: {a: {env: {T: "${{ secrets.T }}"}, steps: [{run: ruff format .}]}}}'
scoped "working-directory context" "" '{jobs: {a: {steps: [{run: ruff format ., working-directory: "${{ matrix.d }}"}]}}}'
scoped "release trigger"     ""       '{on: {release: {types: [published]}}, jobs: {a: {steps: [{run: ruff format .}]}}}'
scoped "tag trigger"         ""       '{on: {push: {tags: [v*]}}, jobs: {a: {steps: [{run: ruff format .}]}}}'
scoped "push trigger"        "${RAN}" '{on: [push], jobs: {a: {steps: [{run: ruff format .}]}}}'
scoped "pull request trigger" "${RAN}" '{on: {pull_request: null, release: null}, jobs: {a: {steps: [{run: ruff format .}]}}}'
}

# A push from a linked worktree sets GIT_DIR; a step's own scratch repo must not commit to ours.
rm -rf "${TMP}/repo/.git"
git -C "${TMP}/repo" init -q
git -C "${TMP}/repo" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m ours
cat > "${TMP}/repo/.github/workflows/ci.yml" <<'YAML'
jobs:
  test:
    steps:
      - run: cd "$(mktemp -d "$SCRATCH/XXXX")" && git init -q && git -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m stray
YAML
(cd "${TMP}/repo" && SCRATCH="${TMP}" GIT_DIR="${TMP}/repo/.git" /bin/bash "${SCRIPT}" --no-hook) > "${TMP}/out" 2>&1
if [[ "$(git -C "${TMP}/repo" log --format=%s)" == ours ]]; then echo "ok: hook variables not inherited"
else echo "FAIL: a step committed to the real repo"; failed=1; fi

# gate NAME EXPECTED_WRITES STEP — the pre-push gate must fail, because GitHub (bash -e) would.
gate() {
    check "$1 (writes)" "$2" "${PINNED}" "$3"
    rm -f "${TMP}/log"
    if (cd "${TMP}/repo" && LOG="${TMP}/log" PATH="${TMP}/bin:${PATH}" /bin/bash "${SCRIPT}" --gate --no-hook) > /dev/null 2>&1; then
        echo "FAIL: $1: gate passed"
        failed=1
    else
        echo "ok: $1: gate blocks"
    fi
}
gate "unfixable first tool" $'repo: black .' $'ruff check broken\nblack --check .'
gate "failure then success" "" $'false\necho done'

# assert NAME COMMAND...: record whether COMMAND succeeds.
assert() {
    local name="$1"; shift
    if "$@" > /dev/null; then echo "ok: ${name}"; else echo "FAIL: ${name}"; cat "${TMP}/out"; failed=1; fi
}
run_local_ci() { (cd "${TMP}/repo" && LOG="${TMP}/log" /bin/bash "${SCRIPT}" --no-hook "$@") > "${TMP}/out" 2>&1; }

# gate_blocks NAME WORKFLOW: the gate must not pass a failing or unreadable workflow.
gate_blocks() {
    echo "$2" > "${TMP}/repo/.github/workflows/ci.yml"
    if run_local_ci --gate; then echo "FAIL: $1: gate passed"; failed=1; else echo "ok: $1: gate blocks"; fi
}
gate_blocks "numeric step name"    '{jobs: {a: {steps: [{name: 312, run: "false"}]}}}'
gate_blocks "invalid YAML"         'jobs: {a: ['
gate_blocks "step name with a pipe" '{jobs: {a: {steps: [{name: "Lint | format", run: "false"}]}}}'
assert "step name with a pipe: named in full" grep -q 'run.*Lint | format$' "${TMP}/out"

# The stub fixer passes on its second run without touching the repo.
check "no-op fix" "repo: black ." "${PINNED}" "black --check ."
rm -f "${TMP}/log"
git -C "${TMP}/repo" init -q
PATH="${TMP}/bin:${PATH}" assert "no-op fix: gate passes" run_local_ci --gate

# End to end: a real push through the installed hook. This stub really edits app.txt.
mkdir "${TMP}/e2e"
cp "${TMP}/bin/pip" "${TMP}/e2e/pip"
cp "${TMP}/bin/pip" "${TMP}/e2e/npm"
cat > "${TMP}/e2e/black" <<'STUB'
#!/bin/sh
case " $* " in
    *" --version "*) echo "black 1.2.3" ;;
    *" --check "*) ! grep -q BAD app.txt ;;
    *) echo good > app.txt ;;
esac
STUB
chmod +x "${TMP}/e2e/"*

# push_gate TOOL INSTALL_STEP CHECK_STEP
push_gate() {
    local repo="${TMP}/repo" remote="${TMP}/remote.git" tool="$1"
    rm -rf "${repo}" "${remote}"
    git init -q --bare "${remote}"
    git init -q "${repo}"
    mkdir -p "${repo}/.github/workflows" "${repo}/node_modules/.bin" "${repo}/node_modules/prettier"
    cp "${TMP}/e2e/black" "${repo}/node_modules/.bin/prettier"
    echo '{"version": "1.2.3"}' > "${repo}/node_modules/prettier/package.json"
    echo '{"packages": {"node_modules/prettier": {"version": "1.2.3"}}}' > "${repo}/package-lock.json"
    echo node_modules > "${repo}/.gitignore"
    printf 'jobs:\n  lint:\n    steps:\n      - run: %s\n      - run: %s\n' "$2" "$3" > "${repo}/.github/workflows/ci.yml"
    echo BAD > "${repo}/app.txt"
    echo clean > "${repo}/other.txt"
    git -C "${repo}" config user.name test
    git -C "${repo}" config user.email test@example.invalid
    git -C "${repo}" remote add origin "${remote}"
    git -C "${repo}" add .
    (cd "${repo}" && /bin/bash "${SCRIPT}" --install-hook pre-commit) > /dev/null
    git -C "${repo}" commit -qm "badly formatted" > /dev/null 2>&1
    echo dirty > "${repo}/other.txt"
    (cd "${repo}" && /bin/bash "${SCRIPT}" --install-hook pre-push) > /dev/null

    if git -C "${repo}" push -q origin HEAD:main > "${TMP}/out" 2>&1; then
        echo "FAIL: ${tool}: unformatted commit was pushed"; failed=1
    else
        echo "ok: ${tool}: unformatted commit blocked"
    fi
    assert "${tool}: names the fixed file" grep -q '^  - app.txt$' "${TMP}/out"
    assert "${tool}: says commit and push again" grep -qi 'commit .*push again' "${TMP}/out"
    if grep -q other.txt "${TMP}/out"; then echo "FAIL: ${tool}: blamed a file that was already dirty"; failed=1; fi

    git -C "${repo}" commit -qm "formatted" app.txt || true
    assert "${tool}: push succeeds once the fix is committed" git -C "${repo}" push origin HEAD:main
    assert "${tool}: remote has the fix" test "$(git -C "${remote}" show main:app.txt)" = good
}
PATH="${TMP}/e2e:${PATH}" push_gate black "pip install black==1.2.3" "black --check ."
PATH="${TMP}/e2e:${PATH}" push_gate prettier "npm ci" "node_modules/.bin/prettier --check ."

# Another tool rewrites the slot after we chained a hook: neither hook may be lost.
hooks="${TMP}/repo/.git/hooks"
printf '#!/bin/sh\n# first\n' > "${hooks}/pre-commit"
(cd "${TMP}/repo" && /bin/bash "${SCRIPT}" --install-hook pre-commit) > /dev/null
printf '#!/bin/sh\n# second\n' > "${hooks}/pre-commit"
if (cd "${TMP}/repo" && /bin/bash "${SCRIPT}" --install-hook pre-commit) > "${TMP}/out" 2>&1; then
    echo "FAIL: reinstall over two foreign hooks succeeded"; failed=1
fi
assert "reinstall keeps the chained hook" grep -q first "${hooks}/pre-commit.local-ci-prev"
assert "reinstall keeps the new hook" grep -q second "${hooks}/pre-commit"

# --sync installs from PyPI, so npm tools and the project's own name must never reach pip.
echo '{"packages": {"node_modules/eslint": {"version": "9.0.0"}}}' > "${TMP}/repo/package-lock.json"
printf '[tool.poetry]\nmy-internal-app = "0.1.0"\n' > "${TMP}/repo/pyproject.toml"
echo '{jobs: {a: {steps: [{run: npm ci}, {run: pip install ruff==1.2.3 .}]}}}' > "${TMP}/repo/.github/workflows/ci.yml"
mkdir -p "${TMP}/repo/.git/gal-venv/bin"
echo "PATH='${TMP}/e2e':\$PATH" > "${TMP}/repo/.git/gal-venv/bin/activate"
run_local_ci --sync
assert "--sync installs only black and ruff" grep -q '^  pip install ruff==1.2.3$' "${TMP}/out"

# Actions cannot run locally, so they are listed and counted; checkout and setup-* are not.
cat > "${TMP}/repo/.github/workflows/ci.yml" <<'YAML'
jobs:
  scan:
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-python@v5
      - uses: gitleaks/gitleaks-action@v2
      - name: Deep scan
        uses: trufflesecurity/trufflehog@v3
      - run: "true"
  shared:
    uses: example/ci/.github/workflows/lint.yml@v1
YAML
run_local_ci --gate
assert "actions counted as skipped" grep -q '3 skipped (CI-only)' "${TMP}/out"
assert "action listed as unverified" grep -q 'skip.*gitleaks/gitleaks-action.*unverified' "${TMP}/out"
assert "named action listed" grep -q 'skip.*Deep scan.*trufflesecurity/trufflehog' "${TMP}/out"
assert "reusable workflow listed" grep -q 'skip.*shared.*lint.yml' "${TMP}/out"
if grep -Eq 'checkout|setup-python' "${TMP}/out"; then echo "FAIL: plumbing actions listed"; failed=1; fi

# gate_passes NAME WORKFLOW
gate_passes() {
    echo "$2" > "${TMP}/repo/.github/workflows/ci.yml"
    if run_local_ci --gate; then echo "ok: $1: gate passes"; else echo "FAIL: $1: gate blocked"; cat "${TMP}/out"; failed=1; fi
}
rm -rf "${TMP}/repo"
git init -q "${TMP}/repo"
mkdir -p "${TMP}/repo/.github/workflows"

gate_blocks "test output that says command not found" '{jobs: {a: {steps: [{run: "echo x: command not found; false"}]}}}'
gate_passes "a missing tool (exit 127)" '{jobs: {a: {steps: [{run: no-such-tool-here}]}}}'

# env: is not applied, so a step that has any is skipped: without it the step may do something else.
printf '#!/bin/sh\n: > marker\n' > "${TMP}/repo/all.sh"; chmod +x "${TMP}/repo/all.sh"
for name in DEPLOY DRY_RUN; do
    rm -f "${TMP}/repo/marker"
    gate_passes "${name}: true wrapper" "{env: {${name}: true}, jobs: {a: {steps: [{run: ./all.sh}]}}}"
    assert "${name}: true wrapper did not run" test ! -e "${TMP}/repo/marker"
    assert "${name}: reason shown" grep -q 'skip.*step has env, which ci-local does not apply' "${TMP}/out"
done

# listed_skipped WORKFLOW...
listed_skipped() {
    local wf
    for wf in "$@"; do
        echo "${wf}" > "${TMP}/repo/.github/workflows/ci.yml"
        run_local_ci --list
        assert "skipped: ${wf}" grep -q 'Runnable: 0 ' "${TMP}/out"
    done
}
# shellcheck disable=SC2016  # literal workflow text
listed_skipped '{jobs: {a: {env: {TOOL: aws}, steps: [{run: "\"$TOOL\" s3 sync . x"}]}}}' \
    '{jobs: {a: {steps: [{run: "true", env: {A: b}}]}}}' \
    '{env: "${{ fromJSON(vars.E) }}", jobs: {a: {steps: [{run: "true"}]}}}' \
    '{jobs: {a: {steps: [{run: "echo x >> \"$GITHUB_PATH\""}]}}}' \
    '{jobs: {a: {steps: [{run: "true", shell: python}]}}}' \
    '{jobs: {a: {steps: [{run: "true", shell: pwsh}]}}}' \
    '{jobs: {a: {steps: [{run: "true", shell: "bash -el {0}"}]}}}'

# shell: bash means pipefail on GitHub; the unnamed default does not.
gate_blocks "step shell: bash" '{jobs: {a: {steps: [{run: "false | cat", shell: bash}]}}}'
gate_blocks "job default shell: bash" '{jobs: {a: {defaults: {run: {shell: bash}}, steps: [{run: "false | cat"}]}}}'
gate_blocks "workflow default shell: bash" '{defaults: {run: {shell: bash}}, jobs: {a: {steps: [{run: "false | cat"}]}}}'
gate_passes "default shell" '{jobs: {a: {steps: [{run: "false | cat"}]}}}'
gate_passes "shell: sh" '{defaults: {run: {shell: bash}}, jobs: {a: {steps: [{run: "false | cat", shell: sh}]}}}'

# A script missing from the repo is a broken workflow, not a missing tool.
gate_blocks "missing repo script" '{jobs: {a: {steps: [{run: ./missing-script.sh}]}}}'
for sh in /bin/bash /bin/dash; do  # they word the error differently; sh is dash on Ubuntu
    printf '#!%s\n./missing-script.sh\n' "${sh}" > "${TMP}/repo/outer.sh"; chmod +x "${TMP}/repo/outer.sh"
    gate_blocks "${sh} script calling a missing script" '{jobs: {a: {steps: [{run: ./outer.sh}]}}}'
    printf '#!%s\nmissing-tool-xyz\n' "${sh}" > "${TMP}/repo/outer.sh"
    gate_passes "${sh} script calling a missing tool" '{jobs: {a: {steps: [{run: ./outer.sh}]}}}'
done

gate_passes "step continue-on-error" '{jobs: {a: {steps: [{run: "false", continue-on-error: true}, {run: echo ran > after}]}}}'
assert "step continue-on-error: later steps run" test -e "${TMP}/repo/after"
assert "step continue-on-error: failure is not called a pass" grep -q '0 failed.*1 failed but allowed\|1 failed but allowed' "${TMP}/out"
if grep -q 'All executed steps passed' "${TMP}/out"; then echo "FAIL: allowed failure reported as all passed"; failed=1; fi
rm -f "${TMP}/repo/after"
gate_passes "job continue-on-error" '{jobs: {a: {continue-on-error: true, steps: [{run: "false"}, {run: echo ran > after}]}}}'
assert "job continue-on-error: job still stops" test ! -e "${TMP}/repo/after"
# shellcheck disable=SC2016  # ${{ }} is GitHub's syntax
gate_blocks "continue-on-error from an expression" '{jobs: {a: {steps: [{run: "false", continue-on-error: "${{ matrix.x }}"}]}}}'

# Two workflows pin different versions: neither is "CI's", so nothing is rewritten.
echo '{jobs: {a: {steps: [{run: pip install black==1.2.3}]}}}' > "${TMP}/repo/.github/workflows/a.yml"
echo '{jobs: {b: {steps: [{run: pip install black==9.9.9}, {run: black --check .}]}}}' > "${TMP}/repo/.github/workflows/ci.yml"
rm -f "${TMP}/log"
PATH="${TMP}/bin:${PATH}" run_local_ci
assert "conflicting pins: no rewrite" test ! -e "${TMP}/log"
rm "${TMP}/repo/.github/workflows/a.yml"

# Steps must not rewrite the user's real Git identity, but still see it.
mkdir -p "${TMP}/home"
printf '[user]\n\tname = Real Name\n\temail = real@example.invalid\n' > "${TMP}/home/.gitconfig"
cp "${TMP}/home/.gitconfig" "${TMP}/gitconfig.orig"
# shellcheck disable=SC2016  # literal workflow text
echo '{jobs: {a: {steps: [{run: "test \"$(git config user.name)\" = \"Real Name\" && git config --global user.email ci@example.invalid && test \"$(git config user.email)\" = ci@example.invalid"}]}}}' \
    > "${TMP}/repo/.github/workflows/ci.yml"
assert "git config --global: step sees and sets identity" env -u GIT_CONFIG_GLOBAL -u XDG_CONFIG_HOME HOME="${TMP}/home" \
    /bin/bash -c "cd '${TMP}/repo' && /bin/bash '${SCRIPT}' --gate --no-hook"
assert "git config --global: real config untouched" cmp "${TMP}/home/.gitconfig" "${TMP}/gitconfig.orig"

# Steps see CI=true and no terminal input, so watch-mode runners exit.
# shellcheck disable=SC2016  # literal workflow text
echo '{jobs: {a: {steps: [{run: "test \"$CI\" = true && ! read -r x"}]}}}' > "${TMP}/repo/.github/workflows/ci.yml"
assert "CI=true and empty stdin" bash -c "echo input | (cd '${TMP}/repo' && env -u CI /bin/bash '${SCRIPT}' --gate --no-hook)"

# A failed --sync must not leave its half-built venv active.
mkdir -p "${TMP}/repo/.git/gal-venv/bin" "${TMP}/galbad"
printf '#!/bin/sh\nexit 1\n' > "${TMP}/galbad/pip"; chmod +x "${TMP}/galbad/pip"
echo "PATH='${TMP}/galbad':\$PATH; export VIRTUAL_ENV=galbad" > "${TMP}/repo/.git/gal-venv/bin/activate"
cat > "${TMP}/repo/.github/workflows/ci.yml" <<'YAML'
jobs:
  a:
    steps:
      - run: pip --version >/dev/null 2>&1 || true
      - run: pip install ruff==1.2.3 || true
      - run: case "${VIRTUAL_ENV:-}$PATH" in *galbad*) exit 1 ;; esac
YAML
PATH="${TMP}/bin:${PATH}" assert "failed --sync is undone" run_local_ci --sync --gate

# The JS fixer's re-check must not move later steps into the job's directory.
mkdir -p "${TMP}/repo/sub/node_modules/prettier"
echo '{"version": "1.2.3"}' > "${TMP}/repo/sub/node_modules/prettier/package.json"
echo '{"packages": {"node_modules/prettier": {"version": "1.2.3"}}}' > "${TMP}/repo/sub/package-lock.json"
printf '#!/bin/sh\ncase " $* " in *" --check "*) [ -e fixed ] ;; *) : > fixed ;; esac\n' > "${TMP}/bin/prettier"
printf '#!/bin/sh\nexit 0\n' > "${TMP}/bin/npm"
chmod +x "${TMP}/bin/prettier" "${TMP}/bin/npm"
echo at-root > "${TMP}/repo/root-marker"
echo '{jobs: {a: {steps: [{run: npm ci, working-directory: sub}, {run: prettier --check ., working-directory: sub}]}, b: {steps: [{run: test -e root-marker}]}}}' \
    > "${TMP}/repo/.github/workflows/ci.yml"
PATH="${TMP}/bin:${PATH}" run_local_ci
assert "JS fix: later steps run from the root" grep -q '3 passed, 0 failed' "${TMP}/out"

# --no-hook beats --install-hook (the MCP tool always passes --no-hook).
rm -f "${TMP}/repo/.git/hooks/pre-push"
if (cd "${TMP}/repo" && /bin/bash "${SCRIPT}" --no-hook --install-hook) > "${TMP}/out" 2>&1; then
    echo "FAIL: --no-hook --install-hook succeeded"; failed=1
fi
assert "--no-hook wins" test ! -e "${TMP}/repo/.git/hooks/pre-push"

# Installing into another repo by a relative script path must still point at this script.
mkdir -p "${TMP}/tool"
cp "${SCRIPT}" "${TMP}/tool/local-ci.sh"
(cd "${TMP}/tool" && /bin/bash local-ci.sh --install-hook pre-push "${TMP}/repo") > /dev/null
assert "hook in another repo points at the script" grep -q "tool/local-ci.sh\" --gate" "${TMP}/repo/.git/hooks/pre-push"

# A linked worktree's .git is a file; hooks live in the main repository.
git -C "${TMP}/repo" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m base
git -C "${TMP}/repo" worktree add -q "${TMP}/linked" 2>/dev/null
rm -f "${TMP}/repo/.git/hooks/pre-push"
(cd "${TMP}/linked" && /bin/bash "${SCRIPT}" --install-hook pre-push) > "${TMP}/out" 2>&1 || true
assert "linked worktree: hook installed where git runs it" test -x "${TMP}/repo/.git/hooks/pre-push"

# core.hooksPath: git ignores .git/hooks, and the other directory may serve every repo.
rm -f "${TMP}/repo/.git/hooks/pre-push"
git -C "${TMP}/repo" config core.hooksPath "${TMP}/shared-hooks"
if (cd "${TMP}/repo" && /bin/bash "${SCRIPT}" --install-hook pre-push) > "${TMP}/out" 2>&1; then
    echo "FAIL: core.hooksPath: install reported success"; failed=1
fi
assert "core.hooksPath: nothing written" test ! -e "${TMP}/shared-hooks" -a ! -e "${TMP}/repo/.git/hooks/pre-push"
git -C "${TMP}/repo" config --unset core.hooksPath

# If the wrapper cannot be written, the hook it moved aside goes back.
mkdir -p "${TMP}/nocat"
printf '#!/bin/sh\nexit 1\n' > "${TMP}/nocat/cat"; chmod +x "${TMP}/nocat/cat"
printf '#!/bin/sh\n# mine\n' > "${TMP}/repo/.git/hooks/pre-push"
if (cd "${TMP}/repo" && PATH="${TMP}/nocat:${PATH}" /bin/bash "${SCRIPT}" --install-hook pre-push) > "${TMP}/out" 2>&1; then
    echo "FAIL: unwritable wrapper: install reported success"; failed=1
fi
assert "unwritable wrapper: original hook restored" grep -q mine "${TMP}/repo/.git/hooks/pre-push"
assert "unwritable wrapper: no sidecar left" test ! -e "${TMP}/repo/.git/hooks/pre-push.local-ci-prev"
rm "${TMP}/repo/.git/hooks/pre-push"

# python3 -S hides site-packages, so PyYAML is missing.
printf '#!/bin/sh\nexec "%s" -S "$@"\n' "$(command -v python3)" > "${TMP}/e2e/python3"
chmod +x "${TMP}/e2e/python3"
if PATH="${TMP}/e2e:${PATH}" run_local_ci --gate; then echo "FAIL: ran without PyYAML"; failed=1; fi
assert "missing PyYAML: names it and the venv fix" grep -q 'python3 -m venv .venv && .venv/bin/pip install pyyaml' "${TMP}/out"
exit "${failed}"
