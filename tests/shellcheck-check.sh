#!/bin/bash
# Shellcheck gate (milestone 3, release: the assessment's "shellcheck has 0 errors" as a test):
# every bash/sh script in the repo (graphite/bin, tools, tests, install, migrations, build.sh) must
# have no shellcheck *errors* (-S error; warnings stay advisory). Self-check: a script with a real
# error must be caught, so the gate can't pass by checking nothing. Skips if shellcheck is missing.
set -u
cd "$(dirname "$0")/.." || exit 1
command -v shellcheck >/dev/null || { echo "SKIP: shellcheck not installed"; exit 0; }
ok=0 fails=0; pass() { echo "ok   $1"; ok=$((ok+1)); }; fail() { echo "FAIL $1"; fails=$((fails+1)); }
mapfile -t files < <(for f in graphite/bin/* tools/*.sh tests/*.sh build.sh graphite/install.sh graphite/install/*.sh graphite/migrations/*.sh graphite/boot.sh graphite/pkgs/*/*.install; do
  [[ -f $f ]] && head -1 "$f" | grep -qE '^#!.*\b(bash|sh)\b' && echo "$f"; done)
[[ ${#files[@]} -ge 50 ]] && pass "found ${#files[@]} shell scripts to check" || fail "only ${#files[@]} scripts found"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
printf '#!/bin/bash\nf() {\n  echo hi\n' > "$T/bad.sh"
! shellcheck -S error "$T/bad.sh" >/dev/null 2>&1 && pass "self-check: a script with a syntax error is caught" || fail "shellcheck missed a real error"
out=$(shellcheck -S error "${files[@]}" 2>&1); rc=$?
if [[ $rc == 0 ]]; then pass "0 shellcheck errors in ${#files[@]} scripts"; else fail "shellcheck errors:"; grep '^In ' <<<"$out" | head -20; fi
echo "shellcheck-check ok=$ok fails=$fails"; exit $((fails>0))
