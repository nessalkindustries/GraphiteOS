#!/bin/bash
# shellcheck disable=SC2034,SC2043  # OUT/RC are read inside check() strings (eval)
# `graphite update` pre-update snapshot check (no VM). Runs the real graphite/bin/graphite
# against stub snapper/sudo/pacman: a failed snapshot must stop the update before pacman runs,
# --allow-no-snapshot overrides it, and systems without a Snapper root config keep updating.
set -u
R=$(cd "$(dirname "$0")/.." && pwd); ok=0; fails=0
pass() { echo "ok   $1"; ok=$((ok+1)); }
fail() { echo "FAIL $1"; fails=$((fails+1)); }
check() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; mkdir -p "$T/bin" "$T/home"
# stubs: nothing here touches the real system (sudo only forwards to the stub snapper/pacman)
cat > "$T/bin/sudo" <<'S'
#!/bin/sh
echo "sudo $*" >> "$STUB_LOG"
case $1 in snapper|pacman) exec "$@" ;; esac
exit 0
S
cat > "$T/bin/snapper" <<'S'
#!/bin/sh
echo "snapper $*" >> "$STUB_LOG"
if [ "${SNAPPER_FAIL:-0}" = 1 ]; then echo "Creating snapshot failed: No space left on device" >&2; exit 1; fi
case " $* " in *" list "*)
  [ "${SNAPPER_LIST_FAIL:-0}" = 1 ] && { echo "Failure (error.something)." >&2; exit 1; }
  echo number; echo 0; if [ "${SNAPPER_MISSING:-0}" = 1 ]; then echo 41; else echo 42; fi; exit 0 ;;
esac
echo 42
S
cat > "$T/bin/pacman" <<'S'
#!/bin/sh
echo "pacman $*" >> "$STUB_LOG"
[ "$1" = "-Q" ] && exit 1
exit 0
S
printf '#!/bin/sh\necho "graphite-migrate $*" >> "$STUB_LOG"\n' > "$T/bin/graphite-migrate"
# never delete the real pacman sync db if this test is run as root (drop_graphite_sync_db)
cat > "$T/bin/rm" <<'S'
#!/bin/sh
for a in "$@"; do case $a in /var/lib/pacman/*) echo "rm $*" >> "$STUB_LOG"; exit 0 ;; esac; done
exec /bin/rm "$@"
S
chmod +x "$T/bin"/*

# run <snapper-fail 0|1> <have-config 0|1> <args...>  -> RC, OUT, LOG
run() {
  local fail=$1 cfg=$2; shift 2
  LOG=$T/log; : > "$LOG"
  OUT=$(HOME="$T/home" PATH="$T/bin:$PATH" STUB_LOG="$LOG" SNAPPER_FAIL=$fail GRAPHITE_SNAPPER_CONFIG="$T/cfg-$cfg" \
        GRAPHITE_PATH="$R/graphite" bash "$R/graphite/bin/graphite" update --no-news --yes "$@" 2>&1); RC=$?
}
touch "$T/cfg-1"   # cfg-0 does not exist

run 0 1
check "snapshot ok: update runs and prints the snapshot number" '[ $RC = 0 ] && grep -q "pre-update snapshot: #42" <<<"$OUT" && grep -q "^pacman -Syu" "$LOG"'
check "snapshot ok: snapper create was labelled graphite update" 'grep -q "snapper -c root create -c number -p -d graphite update" "$LOG"'

run 1 1
check "snapshot fails: update aborts with a non-zero exit" '[ $RC != 0 ]'
check "snapshot fails: pacman never ran" '! grep -q "^pacman -S" "$LOG"'
check "snapshot fails: migrations did not run" '! grep -q "^graphite-migrate" "$LOG"'
check "snapshot fails: message says what failed and that nothing changed" 'grep -q "pre-update snapshot FAILED: Creating snapshot failed: No space left" <<<"$OUT" && grep -q "Nothing was changed" <<<"$OUT"'
check "snapshot fails: message names the override flag" 'grep -q -- "--allow-no-snapshot" <<<"$OUT"'

run 0 1
check "snapshot ok: verified in snapper's list before pacman" 'grep -q "snapper -c root --csvout list --columns number" "$LOG" && grep -q "#42 verified" <<<"$OUT"'
SNAPPER_MISSING=1 run 0 1
check "snapshot number reported but not in the list: update aborts before pacman" '[ $RC != 0 ] && ! grep -q "^pacman -S" "$LOG" && grep -q "is not in" <<<"$OUT"'
SNAPPER_LIST_FAIL=1 run 0 1
check "snapper list fails: snapshot unverified, update aborts" '[ $RC != 0 ] && ! grep -q "^pacman -S" "$LOG"'
SNAPPER_MISSING=1 run 0 1 --allow-no-snapshot
check "unverified snapshot + --allow-no-snapshot: continues with the warning" '[ $RC = 0 ] && grep -q "^pacman -Syu" "$LOG" && grep -q "WARNING: --allow-no-snapshot" <<<"$OUT"'

run 1 1 --allow-no-snapshot
check "--allow-no-snapshot: update continues after a failed snapshot" '[ $RC = 0 ] && grep -q "^pacman -Syu" "$LOG"'
check "--allow-no-snapshot: prints a loud warning" 'grep -q "WARNING: --allow-no-snapshot given: updating WITHOUT an undo point" <<<"$OUT"'

run 0 1 --allow-no-snapshot
check "--allow-no-snapshot with a working snapshot still takes it" 'grep -q "pre-update snapshot: #42" <<<"$OUT"'

run 1 0
check "no Snapper root config (non-Btrfs): update continues with a notice, snapper not called" '[ $RC = 0 ] && grep -q "no pre-update snapshot: Snapper has no root config" <<<"$OUT" && ! grep -q "^snapper" "$LOG" && grep -q "^pacman -Syu" "$LOG"'

check "unknown update option is still rejected" '! HOME="$T/home" PATH="$T/bin:$PATH" STUB_LOG="$LOG" bash "$R/graphite/bin/graphite" update --bogus >/dev/null 2>&1'
check "help documents --allow-no-snapshot" 'GRAPHITE_PATH="$R/graphite" bash "$R/graphite/bin/graphite" help | grep -q -- "--allow-no-snapshot"'
check "docs/updates.md documents the abort and the override" 'grep -q -- "--allow-no-snapshot" "$R/docs/updates.md" && grep -q -- "--allow-no-snapshot" "$R/docs/recovery.md"'

echo "update-snapshot-check ok=$ok fails=$fails"; exit $((fails>0))
