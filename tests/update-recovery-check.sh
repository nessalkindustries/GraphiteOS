#!/bin/bash
# shellcheck disable=SC2034  # OUT/RC are read inside check() strings (eval)
# graphite update when pacman -Syu fails (no VM, no root, stubs only): it must exit non-zero,
# skip migrations and the last-update stamp, and print the rollback command for the snapshot
# it took (or say there is none). Nothing is rolled back automatically.
set -u
R=$(cd "$(dirname "$0")/.." && pwd); ok=0; fails=0
pass() { echo "ok   $1"; ok=$((ok+1)); }
fail() { echo "FAIL $1"; fails=$((fails+1)); }
check() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; mkdir -p "$T/bin" "$T/home"
w() { printf '#!/bin/sh\n%s\n' "$2" > "$T/bin/$1"; chmod +x "$T/bin/$1"; }
w sudo 'echo "sudo $*" >> "$STUB_LOG"; case $1 in snapper|pacman|rm) exec "$@";; esac; exit 0'
w snapper 'echo "snapper $*" >> "$STUB_LOG"; echo 57'
w pacman 'echo "pacman $*" >> "$STUB_LOG"; [ "$1" = "-Q" ] && exit 1; [ "$1" = "-Syu" ] && [ "$PACMAN_FAIL" = 1 ] && { echo "error: failed to commit transaction (conflicting files)" >&2; exit 1; }; exit 0'
w graphite-migrate 'echo "graphite-migrate $*" >> "$STUB_LOG"'
w rm 'for a in "$@"; do case $a in /var/lib/pacman/*) exit 0;; esac; done; exec /bin/rm "$@"'
w pgrep 'exit 1'; w mountpoint 'exit 1'
run() {  # run PACMAN_FAIL HAVE_SNAPPER_CONFIG
  LOG=$T/log; : > "$LOG"; rm -rf "$T/home/.local"
  OUT=$(HOME="$T/home" PATH="$T/bin:$PATH" STUB_LOG="$LOG" PACMAN_FAIL=$1 GRAPHITE_SNAPPER_CONFIG="$T/cfg-$2" GRAPHITE_PACMAN_LOCK="$T/none" \
    GRAPHITE_PATH="$R/graphite" bash "$R/graphite/bin/graphite" update --no-news --yes 2>&1); RC=$?
}
: > "$T/cfg-1"
ST=$T/home/.local/state/graphite
run 0 1; check "pacman ok: update finishes, migrations run, last-update stamped" '[ $RC = 0 ] && grep -q "^graphite-migrate" "$LOG" && [ -f "$ST/last-update" ]'
run 1 1; check "pacman fails: non-zero exit" '[ $RC != 0 ]'
check "pacman fails: migrations skipped, last-update not stamped" '! grep -q "^graphite-migrate" "$LOG" && [ ! -f "$ST/last-update" ] && [ -f "$ST/last-update-failed" ]'
check "pacman fails: prints the rollback command for this update's snapshot" 'grep -q "graphite rollback 57" <<<"$OUT" && grep -q "pacman FAILED" <<<"$OUT"'
check "pacman fails: nothing rolled back automatically" '! grep -q "btrfs\|rollback" "$LOG"'
run 1 0; check "pacman fails without a snapshot: says rollback cannot undo it" '[ $RC != 0 ] && grep -q "NO pre-update snapshot" <<<"$OUT" && ! grep -q "graphite rollback [0-9]" <<<"$OUT"'
check "docs/recovery.md documents a failed update" 'grep -q "If graphite update fails part-way" "$R/docs/recovery.md"'
echo "update-recovery-check ok=$ok fails=$fails"; exit $((fails>0))
