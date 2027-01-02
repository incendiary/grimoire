#!/usr/bin/env bash
# test-wrong-results.sh: checks and updaters must report what they actually found and change
# only what they should. gh is a stub that logs its arguments.
set -euo pipefail
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE  # inside a hook these point at the real repo

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEVOPS="${ROOT}/clusters/07-devops"
TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "${TMP}"' EXIT
export HOME="${TMP}/home" GH_LOG="${TMP}/gh.log" GIT_CONFIG_NOSYSTEM=1 PYTHONDONTWRITEBYTECODE=1
export PATH="${TMP}/bin:${PATH}"
unset GIT_CONFIG_GLOBAL
mkdir -p "${HOME}" "${TMP}/bin"
git config --global user.name test
git config --global user.email test@example.invalid
git config --global init.defaultBranch main

cat > "${TMP}/bin/gh" <<'STUB'
#!/bin/sh
echo "$*" >> "$GH_LOG"
case "$*" in
    "issue list "*) echo '[{"number":7,"title":"Add login page","body":""}]' ;;
    "api rate_limit "*) echo 5000 ;;
    "run list "*) printf '42\tfailure\n' ;;
esac
STUB
# shellcheck disable=SC2016  # expanded by the stub
printf '#!/bin/sh\nfor a; do [ "$a" = --staged ] && exit 1; [ "${a%%.py}" = "$a" ] || [ -e "$a" ] || exit 1; done\n' > "${TMP}/bin/ruff"
chmod +x "${TMP}/bin/"*

failed=0
# assert NAME COMMAND...: record whether COMMAND succeeds.
assert() {
    local name="$1"; shift
    if "$@" > /dev/null 2>&1; then echo "ok: ${name}"; else echo "FAIL: ${name}"; failed=1; fi
}
fresh() { rm -rf "${TMP:?}/$1"; git init -q "${TMP}/$1"; cd "${TMP}/$1"; }

# --- release-readme-pin ---
fresh pin
git remote add origin "${TMP}/remotes/me/tool.git"
echo 1.2.0 > VERSION
cat > README.md <<'DOC'
git clone -b main https://github.com/me/tool.git
pip install git+https://github.com/me/tool@v1.0.0
- uses: me/tool/action@master
- uses: actions/checkout@v4.1.7
- uses: me/tool@v1.1.0-rc1 # after actions/checkout@v4.1.7
git clone -b main https://github.com/other/x && git clone -b main https://github.com/me/tool
git clone https://github.com/me/tool && cd tool && git checkout v1.0.0
- uses: other/tool@main
git clone -b main https://github.com/me/tool-extras
DOC
assert "check fails on a stale pin" bash -c "! bash '${DEVOPS}/release-readme-pin/check_readme_version.sh'"
bash "${DEVOPS}/release-readme-pin/pin_readme_version.sh" > /dev/null
cat > expected <<'DOC'
git clone -b v1.2.0 https://github.com/me/tool.git
pip install git+https://github.com/me/tool@v1.2.0
- uses: me/tool/action@v1.2.0
- uses: actions/checkout@v4.1.7
- uses: me/tool@v1.2.0 # after actions/checkout@v4.1.7
git clone -b main https://github.com/other/x && git clone -b v1.2.0 https://github.com/me/tool
git clone https://github.com/me/tool && cd tool && git checkout v1.2.0
- uses: other/tool@main
git clone -b main https://github.com/me/tool-extras
DOC
assert "pins this repo's refs and no others" diff expected README.md
assert "check passes after pinning" bash "${DEVOPS}/release-readme-pin/check_readme_version.sh"
echo 'pip install git+https://github.com/me/tool@v1.1.0-rc1' > README.md
assert "check fails on a prerelease pin" bash -c "! bash '${DEVOPS}/release-readme-pin/check_readme_version.sh'"

repin() { python3 "${DEVOPS}/release-readme-pin/repin.py" v1.2.0 "${TMP}/remotes/me/tool.git"; }
assert "prerelease with build metadata is repinned" test "$(echo 'me/tool@v1.1.0-rc.1+build.5' | repin)" = 'me/tool@v1.2.0'
other='gh repo clone me/tool && gh repo clone other/x -- -b main'
assert "another repo's clone is left alone" test "$(echo "${other}" | repin)" = "${other}"
other='git clone https://github.com/me/tool && cd ../x && git checkout main'
assert "a checkout elsewhere is left alone" test "$(echo "${other}" | repin)" = "${other}"
assert "60 KB lines take under a second each" python3 - "${DEVOPS}/release-readme-pin/repin.py" <<'PY'
import subprocess, sys
for line in ("x" * 60000, "me/tool " + "x" * 60000, "me/tool " + "@" * 60000, "me/tool " + "x@main" * 10000):
    subprocess.run([sys.executable, sys.argv[1], "v1.2.0", "/r/me/tool.git"], input=line, text=True,
                   stdout=subprocess.DEVNULL, check=True, timeout=1)
PY

# --- roadmap-sync ---
fresh sync
printf -- '- [ ] Add Windows support\n- [ ] Add login page\n- [ ] Add settings page\n' > ROADMAP.md
cp ROADMAP.md before
sync() { python3 "${DEVOPS}/roadmap-sync/update_roadmap.py" "$@"; }
sync > "${TMP}/out" 2>&1 || true
assert "one shared word is not a match" test -z "$(grep 'Windows' "${TMP}/out")"
assert "--apply needs item numbers" bash -c "! python3 '${DEVOPS}/roadmap-sync/update_roadmap.py' --apply"
assert "nothing written without numbers" cmp ROADMAP.md before
sync --apply 2 > /dev/null || true
assert "ticks only the numbered item" test "$(grep '\[x\]' ROADMAP.md)" = "- [x] Add login page"
printf -- '- [ ] Unrelated work\n' > ROADMAP.md
assert "--apply with no matches fails" bash -c "! python3 '${DEVOPS}/roadmap-sync/update_roadmap.py' --apply 1"

# --- roadmap picker (the script inside SKILL.md) ---
fresh pick
# shellcheck disable=SC2016  # literal sed addresses
sed -n '/^```bash$/,/^```$/p' "${ROOT}/clusters/01-meta/roadmap/SKILL.md" | sed '1d;/^```$/,$d' > "${TMP}/pick.sh"
cat > ROADMAP.md <<'DOC'
## Open items
- [ ] **RA-2: open work**
## Completed programmes
- **Old programme:** done.
DOC
bash "${TMP}/pick.sh" > "${TMP}/out"
assert "picks the open checkbox" grep -q 'RA-2: open work' "${TMP}/out"
assert "roadmap-plan layout gives items a checkbox" grep -q -- '- \[ \] R-<n>' "${ROOT}/clusters/01-meta/roadmap-plan/SKILL.md"

# --- deps-integrity: npm lockfile ---
fresh lock
# shellcheck disable=SC2329  # also run through declare -f
lock() {
    printf '{"lockfileVersion":3,"packages":{"":{},"packages/a":{"version":"1.0.0"},"node_modules/a":{"link":true},"node_modules/b":{"integrity":"%s"}}}' "$1" > package-lock.json
    bash "${DEVOPS}/deps-integrity/check-lockfile-integrity.sh"
}
assert "workspace links pass" lock sha512-abc
echo '{"lockfileVersion":3,"packages":{"node_modules/b":{"integrity":"sha1-abc"}}}' > package-lock.json
assert "a sha1 hash fails" bash -c "! bash '${DEVOPS}/deps-integrity/check-lockfile-integrity.sh'"
echo '{"dependencies":{"b":{"integrity":"sha1-abc"}}}' > package-lock.json
assert "sha1 with no lockfileVersion fails" bash -c "! bash '${DEVOPS}/deps-integrity/check-lockfile-integrity.sh'"

# --- ci-standards: test baseline ---
fresh base
mkdir -p .github/workflows
echo 'runs-on: ubuntu-latest' > .github/workflows/ci.yml
bash "${DEVOPS}/ci-standards/check-test-baseline.sh" . > "${TMP}/out" || true
assert "ubuntu-latest is not a test step" grep -q 'no test step' "${TMP}/out"
echo '      - run: bash tests/run.sh' >> .github/workflows/ci.yml
bash "${DEVOPS}/ci-standards/check-test-baseline.sh" . > "${TMP}/out" || true
assert "a tests/ step counts" grep -q 'test step found' "${TMP}/out"

# --- py-lint --staged with a deletion ---
fresh lint
echo 'x = 1' > gone.py; echo 'y = 1' > kept.py; git add .; git commit -qm base
git rm -q gone.py; echo 'y = 2' > kept.py; git add kept.py
assert "a deleted file does not fail --staged" bash "${DEVOPS}/py-lint/lint-gate.sh" --staged

# --- orient: roadmap items ---
fresh compass
echo '- [ ] Support six-digit codes' > README.md
echo '- [ ] From the roadmap file' > ROADMAP.md
bash "${DEVOPS}/orient/repo-compass.sh" --repo me/tool > "${TMP}/out"
assert "an item containing 'git' is listed" grep -q 'six-digit' "${TMP}/out"
assert "ROADMAP.md is read" grep -q 'From the roadmap file' "${TMP}/out"

# --- orient-morning-run with no open PRs ---
: > "${GH_LOG}"
bash "${DEVOPS}/orient-morning-run/github-morning-run.sh" --repo me/tool > "${TMP}/out"
assert "CI is reported with no open PRs" grep -q 'Run #42: failure' "${TMP}/out"

# --- usage report ---
fresh usage
mkdir -p clusters/c/deps-integrity clusters-private/clusters/c/secret-study mcp-server projects
echo '{"tools":[{"name":"deps-integrity-npm","skill":"clusters/c/deps-integrity/SKILL.md"}]}' > mcp-server/registry.json
echo '[2027-01-01T00:00:00Z] [INFO] [tool-call] Executing: deps-integrity-npm' > mcp.log
python3 "${ROOT}/scripts/usage-report.py" --repo . --projects projects --mcp-log mcp.log > "${TMP}/out"
assert "MCP tool counts for its skill" grep -qE '^deps-integrity +1 ' "${TMP}/out"
assert "private clusters are listed" grep -q '  secret-study' "${TMP}/out"

# --- frontmatter ---
fresh fm
mkdir s
# shellcheck disable=SC2329  # also run through declare -f
skill() { printf -- '---\nname: s\ndescription: "%s"\n---\n' "$1" > s/SKILL.md; bash "${ROOT}/scripts/check-frontmatter.sh" s/SKILL.md; }
assert "escaped quotes pass" skill 'Does a long enough thing. Use when asked to \"do it\" for real.'
assert "unescaped quotes fail" bash -c "$(declare -f skill); ROOT='${ROOT}'; ! skill 'Does a long enough thing. Use when asked to \"do it\" for real.'"

exit "${failed}"
