#!/usr/bin/env bash
# test-ask-before-publishing.sh: the branch, morning-run and publishing scripts must not lose,
# merge or publish work that nobody approved. gh is a stub that logs its arguments.
set -euo pipefail
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE  # inside a hook these point at the real repo

DEVOPS="$(cd "$(dirname "$0")/.." && pwd)/clusters/07-devops"
TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "${TMP}"' EXIT
export HOME="${TMP}/home" GH_LOG="${TMP}/gh.log" GIT_CONFIG_NOSYSTEM=1
export PATH="${TMP}/bin:/usr/bin:/bin"  # no gitleaks, so the audit uses its fallback
unset GIT_CONFIG_GLOBAL
mkdir -p "${HOME}" "${TMP}/bin" "${TMP}/remotes/o"
git config --global user.name test
git config --global user.email private@example.invalid
git config --global init.defaultBranch main
git config --global "url.${TMP}/remotes/.insteadOf" "git@github.com:"

cat > "${TMP}/bin/gh" <<'STUB'
#!/bin/sh
echo "$*" >> "$GH_LOG"
case "$*" in
    "repo view o/arch"*isArchived*) echo true ;;
    "pr view "*" 4 "*) exit 1 ;;
    "pr view "*headRefOid*) echo "sha$5" ;;
    "pr create "*)
        case "$(git remote get-url origin)" in
            */arch-pr.git) exit 1 ;;
            */arch-int.git) kill -TERM "$(cat "$GH_LOG.pid")" ;;
        esac ;;
    "api user "*) echo "1+me@users.noreply.github.com" ;;
    "repo view "*isArchived*) echo false ;;
    "pr list "*tsv*) printf '1\tapp/dependabot\tpassing\n2\tapp/dependabot\tfailing\n3\tmy-dependabot\tstranger\n4\tapp/dependabot\tunreadable\n' ;;
    "pr list "*.number*) printf '1\n2\n3\n' ;;
    "pr checks "*" 2") exit 1 ;;
esac
STUB
chmod +x "${TMP}/bin/gh"

failed=0
# assert NAME COMMAND...: record whether COMMAND succeeds.
assert() {
    local name="$1"; shift
    if "$@" > /dev/null 2>&1; then echo "ok: ${name}"; else echo "FAIL: ${name}"; failed=1; fi
}
commit() { echo "$2" > "$1"; git add "$1"; git commit -qm "$3"; }

# --- orient-branches ---
git init -q --bare "${TMP}/remotes/o/r.git"
git clone -q "git@github.com:o/r.git" "${TMP}/work" 2> /dev/null
cd "${TMP}/work"
commit f base base
git push -q origin main
git checkout -q -b clash; commit f theirs theirs
git checkout -q -b stale main; git push -q origin stale
git checkout -q main; commit f ours ours; git push -q origin main
# A teammate adds a commit to "stale"; the local copy stays behind.
git clone -q -b stale "git@github.com:o/r.git" "${TMP}/mate"
(cd "${TMP}/mate" && commit g work work && git push -q origin stale)
git branch merged
yes | bash "${DEVOPS}/orient-branches/branch-surface-resolve.sh" --prune-stale > /dev/null 2>&1 || true
assert "prune keeps a remote branch with unmerged commits" git ls-remote --exit-code origin refs/heads/stale
assert "prune still deletes a merged branch" test -z "$(git branch --list merged)"

git merge clash > /dev/null || true
echo resolved > f; git add f

bash "${DEVOPS}/orient-branches/branch-surface-resolve.sh" > "${TMP}/out" 2>&1 || true
assert "report keeps a merge in progress" test -e .git/MERGE_HEAD
assert "report keeps the staged resolution" grep -qx resolved f
assert "report finds the conflict" grep -q 'CONFLICT.*clash' "${TMP}/out"

# --- orient-morning-run ---
bash "${DEVOPS}/orient-morning-run/github-morning-run.sh" --repo o/r --merge > /dev/null 2>&1
merged="$(grep '^pr merge' "${GH_LOG}" || true)"
assert "merges a passing Dependabot PR" grep -q ' 1 ' <<< "${merged}"
assert "does not merge a failing one" test -z "$(grep ' 2 ' <<< "${merged}")"
assert "does not merge a lookalike author" test -z "$(grep ' 3 ' <<< "${merged}")"
assert "merges only the commit whose checks it read" grep -q -- '--match-head-commit sha1$' <<< "${merged}"
assert "reads the head before the checks" test "$(grep -E '^pr (view|checks) .* 1( |$)' "${GH_LOG}" | head -1 | cut -c1-7)" = "pr view"
assert "does not merge when the head is unreadable" test -z "$(grep ' 4 ' <<< "${merged}")"
assert "does not queue a merge for later" test -z "$(grep -e '--auto' <<< "${merged}")"

# --- publish-secret-scan ---
echo "# stricter rules" > .gitleaks.toml
git add .gitleaks.toml; git commit -qm config; git push -q origin main
before="$(git rev-parse main)"
bash "${DEVOPS}/publish-secret-scan/bootstrap-security.sh" o/r > /dev/null 2>&1
git fetch -q origin
assert "default branch is not pushed" test "$(git rev-parse origin/main)" = "${before}"
assert "opens a PR" grep -q '^pr create' "${GH_LOG}"
assert "keeps an existing gitleaks config" test "$(git show origin/chore/secret-scanning:.gitleaks.toml)" = "# stricter rules"
assert "adds the workflow" git cat-file -e origin/chore/secret-scanning:.github/workflows/secret-scan.yml
assert "commits with the noreply address" test "$(git log -1 --format=%ae%ce origin/chore/secret-scanning)" = \
    "1+me@users.noreply.github.com1+me@users.noreply.github.com"

# A failing or half-finished repo must be left archived, and must not stop the others.
new_remote() { git clone -q --bare "${TMP}/remotes/o/r.git" "${TMP}/remotes/o/$1.git"; git -C "${TMP}/remotes/o/$1.git" branch -qD chore/secret-scanning; }
for r in arch-push arch-pr arch-int good; do new_remote "$r"; done
git clone -q --bare "${TMP}/remotes/o/r.git" "${TMP}/remotes/o/arch-again.git"
printf '#!/bin/sh\nexit 1\n' > "${TMP}/remotes/o/arch-push.git/hooks/pre-receive"
chmod +x "${TMP}/remotes/o/arch-push.git/hooks/pre-receive"
bootstrap() {
    : > "${GH_LOG}"; rc=0
    # shellcheck disable=SC2016  # expanded by the inner shell
    bash -c 'echo $$ > "$GH_LOG.pid"; exec bash "$@"' - "${DEVOPS}/publish-secret-scan/bootstrap-security.sh" "$@" > "${TMP}/out" 2>&1 || rc=$?
}
bootstrap o/arch-again o/good
assert "existing branch: exits cleanly" test "${rc}" = 0
assert "existing branch: says it was skipped" grep -q 'Skipped: branch chore/secret-scanning already exists' "${TMP}/out"
assert "existing branch: changes nothing" test -z "$(grep -E '^repo (un)?archive o/arch-again' "${GH_LOG}")"
assert "existing branch: later repos run" grep -q '^pr create' "${GH_LOG}"
new_remote good2
for r in arch-push arch-pr; do
    bootstrap "o/$r" o/good2
    assert "$r: exits non-zero" test "${rc}" != 0
    assert "$r: re-archived" grep -q "^repo archive o/$r " "${GH_LOG}"
    assert "$r: the next repo still runs" git -C "${TMP}/remotes/o/good2.git" rev-parse --verify chore/secret-scanning
    git -C "${TMP}/remotes/o/good2.git" branch -qD chore/secret-scanning || true
done
bootstrap o/arch-int
assert "interrupt: exits non-zero" test "${rc}" != 0
assert "interrupt: re-archived" grep -q '^repo archive o/arch-int ' "${GH_LOG}"

# --- orient-branches: the local copy and origin differ ---
git init -q --bare "${TMP}/remotes/o/b.git"
git clone -q "git@github.com:o/b.git" "${TMP}/b" 2> /dev/null
cd "${TMP}/b"
commit f base base; git push -q origin main
for b in behind-clash behind ahead split; do git checkout -q -b "$b" main; git push -q origin "$b"; done
git clone -q "git@github.com:o/b.git" "${TMP}/b2"
(cd "${TMP}/b2"
 git checkout -q behind-clash; commit f theirs "remote clash"; git push -q origin behind-clash
 git checkout -q behind; commit g g "remote work"; git push -q origin behind
 git checkout -q split; commit h h "remote split"; git push -q origin split)
git checkout -q ahead; commit a a "local work"
git checkout -q split; commit s s "local split"
git checkout -q main; commit f ours ours; git push -q origin main
: > "${GH_LOG}"
bash "${DEVOPS}/orient-branches/branch-surface-resolve.sh" --resolve > "${TMP}/out" 2>&1 || true
assert "remote-only commits: conflict found" grep -q 'CONFLICT.*behind-clash' "${TMP}/out"
assert "remote-only commits: PR text comes from origin" grep -q -- '--head behind --title remote work --body - remote work' "${GH_LOG}"
assert "local-ahead: pushed before the PR" test "$(git ls-remote origin refs/heads/ahead | cut -f1)" = "$(git rev-parse ahead)"
assert "local-ahead: report counts unpushed commits" grep -q 'READY.* ahead — 1 commit(s), 1 not pushed yet$' "${TMP}/out"
assert "level with origin: no unpushed count" grep -q 'READY.* behind — 1 commit(s)$' "${TMP}/out"
assert "local-ahead: PR text" grep -q -- '--head ahead --title local work' "${GH_LOG}"
assert "diverged: flagged" grep -q 'CONFLICT.*split.*DIVERGED' "${TMP}/out"
assert "diverged: no PR" test -z "$(grep -- '--head split --title' "${GH_LOG}")"

# --- orient-branches: squash merges, origin/HEAD, a stale local main, one push each ---
git init -q --bare "${TMP}/remotes/o/s.git"
git clone -q "git@github.com:o/s.git" "${TMP}/s" 2> /dev/null
cd "${TMP}/s"
commit f base base; git push -q origin main
git remote set-head origin main
git checkout -q -b squashed; commit q q "squashed work"; git push -q origin squashed
git checkout -q -b open main; commit o o "open work"; git push -q origin open
git checkout -q main; git merge -q --squash squashed > /dev/null; git commit -qm "squashed work (#1)"
git push -q origin main
git reset -q --hard HEAD~1  # local main is now behind
git checkout -q -b fresh origin/main --no-track; commit n n "new work"; git checkout -q main
# shellcheck disable=SC2016  # expanded by the hook
printf '#!/bin/sh\necho "$1" >> "$GH_LOG.push"\n' > .git/hooks/pre-push; chmod +x .git/hooks/pre-push
: > "${GH_LOG}"; rc=0
bash "${DEVOPS}/orient-branches/branch-surface-resolve.sh" --resolve > "${TMP}/out" 2>&1 || rc=$?
assert "stale local main: --resolve finishes" test "${rc}" = 0
assert "origin/HEAD is not listed as a branch" test -z "$(grep -E '\] +(origin|HEAD) ' "${TMP}/out")"
assert "squash-merged: reported as merged" grep -q 'MERGED.* squashed:' "${TMP}/out"
assert "squash-merged: no PR" test -z "$(grep -- "^pr create.*--head squashed" "${GH_LOG}")"
assert "local-only: PR opened" grep -q -- '--head fresh --title new work --body - new work$' "${GH_LOG}"
assert "local-only: pushed once" test "$(grep -c . "${GH_LOG}.push")" = 1
git ls-remote origin > "${TMP}/refs"
yes | bash "${DEVOPS}/orient-branches/branch-surface-resolve.sh" --prune-stale > /dev/null 2>&1 || true
assert "squash-merged: never pruned" test "$(git ls-remote origin)" = "$(cat "${TMP}/refs")"

# A branch level with an unpushed local main must not be published.
git pull -q origin main
commit u u "unpushed main work"; git branch level
: > "${GH_LOG}"
bash "${DEVOPS}/orient-branches/branch-surface-resolve.sh" --resolve > "${TMP}/out" 2>&1 || true
assert "level with unpushed main: stale" grep -q 'STALE.* level: 0 commits ahead of local main' "${TMP}/out"
assert "level with unpushed main: not pushed" test -z "$(git ls-remote origin refs/heads/level)"
yes | bash "${DEVOPS}/orient-branches/branch-surface-resolve.sh" --prune-stale > /dev/null 2>&1 || true
assert "level with unpushed main: pruned" test -z "$(git branch --list level)"
assert "level with unpushed main: commit kept" git merge-base --is-ancestor HEAD main

# A pushed branch that only an unpushed local main holds stays visible and is not pruned.
git checkout -q -b feat main; commit p p "feat work"; git push -q origin feat
git checkout -q main; git merge -q --ff-only feat
bash "${DEVOPS}/orient-branches/branch-surface-resolve.sh" > "${TMP}/out" 2>&1 || true
assert "pushed, only in local main: ready" grep -qE '(READY|HAS-PR).* feat ' "${TMP}/out"
yes | bash "${DEVOPS}/orient-branches/branch-surface-resolve.sh" --prune-stale > /dev/null 2>&1 || true
assert "pushed, only in local main: remote kept" git ls-remote --exit-code origin refs/heads/feat
# Fast-forwarding that branch onto more unpushed work must not publish it.
commit w w "more unpushed main work"; git branch -f feat main
bash "${DEVOPS}/orient-branches/branch-surface-resolve.sh" --resolve > /dev/null 2>&1 || true
assert "unpushed main work is not pushed to the branch" test "$(git ls-remote origin refs/heads/feat | cut -f1)" = "$(git rev-parse main~1)"

# --- publish ---
cd "${TMP}/work"
echo "-----BEGIN RSA PRIVATE"" KEY-----" > key
git add key; git commit -qm key; git rm -q key; git commit -qm "remove key"
bash "${DEVOPS}/publish/audit_history.sh" . > "${TMP}/out" 2>&1
assert "audit without gitleaks finds a private key in history" grep -q 'HIT: .*PRIVATE KEY' "${TMP}/out"

exit "${failed}"
