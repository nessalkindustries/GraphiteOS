#!/bin/bash
# The smoke test's launcher-open logic (tests/smoke.sh, SMOKE-LAUNCHER block) run on the box with
# stubs: a dispatch Hyprland never ran (VM timing) must not fail "opened every time its command
# ran"; a launcher command that ran but did not open must fail it. (VM run 5: "attempts: 2".)
set -u
cd "$(dirname "$0")/.." || exit 1
ok=0 fails=0; pass() { echo "ok   $1"; ok=$((ok+1)); }; fail() { echo "FAIL $1"; fails=$((fails+1)); }
T=$(mktemp -d); trap 'rm -rf "$T"; rm -f /tmp/gl.log' EXIT
blk=$(sed -n '/# SMOKE-LAUNCHER-BEGIN/,/# SMOKE-LAUNCHER-END/p' tests/smoke.sh)
[[ -n $blk ]] && pass "smoke.sh has the launcher block" || fail "no SMOKE-LAUNCHER block"
# scenario: LOST = attempts whose dispatch is lost; DEAD = attempts that run but never map
sim() { LOST=$1 DEAD=$2 bash -c '
  n=0; echo 0 > '"$T"'/n
  sleep() { :; }; seq() { command seq "$@" | head -2; }
  qs() { echo false; }; timeout() { shift; "$@"; }
  graphite-launcher() { :; }
  hlayers() { :; }
  graphite-hypr-dispatch() { n=$(( $(cat '"$T"'/n) + 1 )); echo $n > '"$T"'/n
    [ "$n" -le "$LOST" ] && return 0
    sh -c "$2"; [ "$n" -le $((LOST + DEAD)) ] || touch '"$T"'/mapped; }
  lmapped() { [ -e '"$T"'/mapped ]; }
  rm -f '"$T"'/mapped
  '"$blk"'
  echo "a=$a delivered_fail=$lfail_delivered"'; }
out=$(sim 0 0); [[ $out == *"a=1 delivered_fail=0"* ]] && pass "opens first time: attempts 1, no failure" || fail "first: $out"
out=$(sim 1 0); [[ $out == *"a=2 delivered_fail=0"* && $out == *"never ran (dispatch lost)"* ]] && pass "lost first dispatch (VM timing): retried, not counted as a launcher failure" || fail "lost: $out"
out=$(sim 0 1); [[ $out == *"a=2 delivered_fail=1"* && $out == *"command ran ("* ]] && pass "command ran but launcher did not open: counted as a real failure" || fail "dead: $out"
grep -q 'check "launcher opened every time its command ran' tests/smoke.sh && pass "the check fails only on ran-but-not-opened" || fail "check missing"
echo "smoke-launcher-check ok=$ok fails=$fails"; exit $((fails>0))
