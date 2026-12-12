#!/bin/bash
# shellcheck disable=SC2034  # OUT/RC are read inside check() strings (eval)
# graphite update preflight (no VM, no root): a pacman db lock or too little free space on / or
# /boot stops the update before the snapshot and before pacman, with nothing changed and a message
# that says what to do. The lock is never deleted automatically. Stubs only.
set -u
R=$(cd "$(dirname "$0")/.." && pwd); ok=0; fails=0
pass() { echo "ok   $1"; ok=$((ok+1)); }
fail() { echo "FAIL $1"; fails=$((fails+1)); }
check() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; mkdir -p "$T/bin" "$T/home"
w() { printf '#!/bin/sh\n%s\n' "$2" > "$T/bin/$1"; chmod +x "$T/bin/$1"; }
w sudo 'echo "sudo $*" >> "$STUB_LOG"; case $1 in snapper|pacman|rm) exec "$@";; esac; exit 0'
w snapper 'echo "snapper $*" >> "$STUB_LOG"; echo 42'
w pacman 'echo "pacman $*" >> "$STUB_LOG"; [ "$1" = "-Q" ] && exit 1; exit 0'
w graphite-migrate 'echo "graphite-migrate $*" >> "$STUB_LOG"'
w pgrep '[ "$STUB_PACMAN_RUNNING" = 1 ]'
w mountpoint '[ "$STUB_BOOT_MOUNTED" = 1 ]'
w df 'echo Avail; case "$*" in *" /"|*" /") echo "$STUB_ROOT_MB";; *) echo "$STUB_BOOT_MB";; esac'
w rm 'for a in "$@"; do case $a in /var/lib/pacman/*) echo "rm $*" >> "$STUB_LOG"; exit 0;; esac; done; exec /bin/rm "$@"'
run() {  # run LOCK(0|1) PACMAN_RUNNING ROOT_MB BOOT_MOUNTED BOOT_MB
  LOG=$T/log; : > "$LOG"; rm -f "$T/db.lck"; [ "$1" = 1 ] && : > "$T/db.lck"
  OUT=$(HOME="$T/home" PATH="$T/bin:$PATH" STUB_LOG="$LOG" STUB_PACMAN_RUNNING=$2 STUB_ROOT_MB=$3 STUB_BOOT_MOUNTED=$4 STUB_BOOT_MB=$5 \
    GRAPHITE_PACMAN_LOCK="$T/db.lck" GRAPHITE_BOOT_DIR=/boot GRAPHITE_SNAPPER_CONFIG="$T/cfg" GRAPHITE_PATH="$R/graphite" \
    bash "$R/graphite/bin/graphite" update --no-news --yes 2>&1); RC=$?
}
: > "$T/cfg"
nothing_changed() { ! grep -q "^snapper" "$LOG" && ! grep -q "^pacman -S" "$LOG" && ! grep -q "^graphite-migrate" "$LOG"; }
run 0 0 50000 1 800; check "healthy: update runs (snapshot + pacman -Syu)" '[ $RC = 0 ] && grep -q "^snapper" "$LOG" && grep -q "^pacman -Syu" "$LOG"'
run 1 0 50000 1 800; check "stale lock: stops, nothing changed" '[ $RC != 0 ] && nothing_changed'
check "stale lock: message names the lock and the manual fix" 'grep -q "lock exists" <<<"$OUT" && grep -q "sudo rm $T/db.lck" <<<"$OUT"'
check "stale lock: lock is NOT deleted automatically" '[ -e "$T/db.lck" ] && ! grep -q "db.lck" "$LOG"'
run 1 1 50000 1 800; check "pacman running: stops and says wait, nothing changed" '[ $RC != 0 ] && grep -q "already running" <<<"$OUT" && nothing_changed'
run 0 0 1000 1 800; check "under 3 GiB free on /: stops before snapshot, nothing changed" '[ $RC != 0 ] && grep -q "only 1000 MiB free on /" <<<"$OUT" && nothing_changed'
run 0 0 50000 1 50; check "under 200 MiB free on /boot: stops, nothing changed" '[ $RC != 0 ] && grep -q "free on /boot" <<<"$OUT" && nothing_changed'
run 0 0 50000 0 50; check "/boot not a separate mount: not checked" '[ $RC = 0 ] && grep -q "^pacman -Syu" "$LOG"'
check "doctor checks for a stale lock and runs pacman -Dk" 'grep -q "no stale pacman database lock" "$R/graphite/bin/graphite" && grep -q "pacman -Dk" "$R/graphite/bin/graphite"'
check "docs/updates.md documents the preflight" 'grep -q "db.lck" "$R/docs/updates.md" && grep -q "paccache -rk1" "$R/docs/updates.md"'
echo "update-preflight-check ok=$ok fails=$fails"; exit $((fails>0))
