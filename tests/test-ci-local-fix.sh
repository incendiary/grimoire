#!/usr/bin/env bash
# test-ci-local-fix.sh — local-ci.sh runs the fixer that matches the failed step, and nothing else.
# Stub tools log their arguments and fail while checking until something has been written.
set -euo pipefail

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
exit "${failed}"
