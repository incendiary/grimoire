#!/usr/bin/env bash
# test-deps-integrity.sh: the dependency gates must fail or warn when nothing was verified.
set -euo pipefail

DIR="$(cd "$(dirname "$0")/.." && pwd)/clusters/07-devops/deps-integrity"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT
mkdir -p "${TMP}/bin" "${TMP}/npm/node_modules" "${TMP}/uv" "${TMP}/poetry"
cat > "${TMP}/bin/npm" <<'STUB'
#!/bin/sh
[ "$1" = "--version" ] && { echo 11.0.0; exit 0; }
echo "$NPM_OUT"
exit "$NPM_RC"
STUB
chmod +x "${TMP}/bin/npm"

failed=0
# expect NAME WANTED_EXIT WANTED_TEXT COMMAND...
expect() {
    local name="$1" want="$2" text="$3" rc=0 out
    shift 3
    out="$("$@" 2>&1)" || rc=$?
    if [[ "${rc}" == "${want}" && "${out}" == *"${text}"* ]]; then echo "ok: ${name}"
    else printf 'FAIL: %s (exit %s)\n%s\n' "${name}" "${rc}" "${out}"; failed=1; fi
}
# npm_case NAME WANTED_EXIT WANTED_TEXT NPM_EXIT NPM_OUTPUT
npm_case() {
    expect "$1" "$2" "$3" env PATH="${TMP}/bin:${PATH}" NPM_RC="$4" NPM_OUT="$5" \
        bash "${DIR}/check-provenance.sh" "${TMP}/npm"
}
npm_case "all verified"           0 "[PASS] All 5"  0 "5 packages have verified registry signatures"
npm_case "one invalid signature"  1 "[FAIL] 1 pack" 1 $'4 packages have verified registry signatures\n1 package has an invalid registry signature:'
npm_case "one invalid attestation" 1 "[FAIL] 1 pack" 1 $'5 packages have verified registry signatures\n1 package has an invalid attestation:'
npm_case "one missing signature"  0 "[WARN] 1 pack" 1 $'4 packages have verified registry signatures\n1 package has a missing registry signature'
npm_case "network error"          1 "verified nothing" 1 "npm error network request failed"

printf '[[package]]\nname = "x"\n' | tee "${TMP}/uv/uv.lock" > "${TMP}/poetry/poetry.lock"
echo '[tool.poetry]' > "${TMP}/poetry/pyproject.toml"
for tool in uv poetry; do
    expect "${tool}.lock without hashes" 1 "[WARN] No sha256 hashes" \
        bash "${DIR}/check-python-lockfile-integrity.sh" --strict "${TMP}/${tool}"
done
echo 'hash = "sha256:00"' >> "${TMP}/uv/uv.lock"
expect "uv.lock with hashes" 0 "[PASS] uv.lock contains" \
    bash "${DIR}/check-python-lockfile-integrity.sh" "${TMP}/uv"
exit "${failed}"
