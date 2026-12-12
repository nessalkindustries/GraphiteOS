#!/bin/bash
# shellcheck disable=SC2034  # OUT/RC/LOG are read inside check() strings (eval)
# Installer finish-step check (no VM, no root). The last install step used to run a bare
# "umount -R /mnt", so a leftover chrooted helper (gpg-agent) made it fail with "target is busy"
# and the installer then reported "nothing was installed". finish_unmount now kills leftovers and
# retries. Extracts the real functions from graphite-iso-install and runs them against stubs.
set -u
R=$(cd "$(dirname "$0")/.." && pwd); ok=0; fails=0
pass() { echo "ok   $1"; ok=$((ok+1)); }
fail() { echo "FAIL $1"; fails=$((fails+1)); }
check() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }
S=$R/graphite/bin/graphite-iso-install

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; mkdir "$T/bin"
printf '#!/bin/sh\n:\n' > "$T/bin/sleep"
cat > "$T/bin/umount" <<'EOF'
#!/bin/sh
n=$(cat "$STUB_DIR/n" 2>/dev/null || echo 0); n=$((n+1)); echo $n > "$STUB_DIR/n"
echo "umount $*" >> "$STUB_DIR/log"
[ "$n" -le "$BUSY_TIMES" ] && { echo "umount: /mnt: target is busy." >&2; exit 32; }
exit 0
EOF
printf '#!/bin/sh\necho "cryptsetup $*" >> "$STUB_DIR/log"\n' > "$T/bin/cryptsetup"
chmod +x "$T"/bin/*

extract() { awk -v f="$1" '$0 ~ "^"f"\\(\\) \\{" {p=1} p {print} p && /^}/ {exit}' "$S"; }
{ extract mnt_holders; extract kill_mnt_procs; extract finish_unmount; } > "$T/funcs.sh"
check "installer defines kill_mnt_procs and finish_unmount" '[ "$(grep -c "^[a-z_]*() {" "$T/funcs.sh")" = 3 ]'

run() {  # run <BUSY_TIMES>  -> sets RC, LOG
  rm -f "$T/n" "$T/log"; : > "$T/log"
  OUT=$(PATH="$T/bin:$PATH" STUB_DIR="$T" BUSY_TIMES=$1 MNT=/nonexistent-mnt bash -c 'source "$1"; finish_unmount' _ "$T/funcs.sh" 2>&1); RC=$?
  LOG=$(cat "$T/log")
}
run 0
check "free mount: one umount, then cryptsetup close, rc 0" '[ $RC = 0 ] && [ "$(grep -c ^umount <<<"$LOG")" = 1 ] && grep -q "cryptsetup close cryptroot" <<<"$LOG"'
run 2
check "busy twice then free: retries, still closes LUKS, rc 0" '[ $RC = 0 ] && [ "$(grep -c ^umount <<<"$LOG")" = 3 ] && grep -q "cryptsetup close cryptroot" <<<"$LOG"'
run 99
check "always busy (even lazily): gives up with the real umount error, rc 32, LUKS not closed" '[ $RC = 32 ] && grep -q "target is busy" <<<"$OUT" && ! grep -q cryptsetup <<<"$LOG"'
check "always busy: tries five times, then lazily, then once more to show the error" '[ "$(grep -c "^umount -R " <<<"$LOG")" = 7 ]'

# kill_mnt_procs must never kill the installer itself and must kill a process whose cwd is on MNT
M=$T/mnt; mkdir "$M"
( cd "$M" && exec sleep 300 ) & V=$!
sleep 0.2 2>/dev/null; command sleep 0.3
KO=$(MNT=$M bash -c 'source "$1"; kill_mnt_procs; echo survived' _ "$T/funcs.sh" 2>&1)
command sleep 0.3
check "kill_mnt_procs kills a process whose cwd is on the target" '! kill -0 $V 2>/dev/null'
check "kill_mnt_procs does not kill its own shell" 'grep -q survived <<<"$KO"'
kill -9 $V 2>/dev/null; wait 2>/dev/null

# a process that is NOT chrooted and whose cwd is elsewhere, but holds an open file on the target
# (the gpg-agent / keyboxd case from the VM run) must be found, listed, and killed
mkdir -p "$M/etc"; : > "$M/etc/held"
( cd / && exec 7<"$M/etc/held" && exec sleep 300 ) & V2=$!
command sleep 0.3
HO=$(MNT=$M bash -c 'source "$1"; mnt_holders' _ "$T/funcs.sh" 2>&1)
check "mnt_holders lists a process with an open file on the target (not chrooted, cwd elsewhere)" 'grep -q "^$V2 " <<<"$HO"'
KO=$(MNT=$M bash -c 'source "$1"; kill_mnt_procs; echo survived' _ "$T/funcs.sh" 2>&1); command sleep 0.3
check "kill_mnt_procs kills the open-file holder" '! kill -0 $V2 2>/dev/null'
kill -9 $V2 2>/dev/null; wait 2>/dev/null
check "mnt_holders lists nothing for an unrelated target" '[ -z "$(MNT=$T/nothing-here bash -c "source \"$T/funcs.sh\"; mnt_holders")" ]'
# still busy at the end: the failure message names the holders
cat > "$T/bin/umount" <<'EOF'
#!/bin/sh
echo "umount: /mnt: target is busy." >&2; exit 32
EOF
FO=$(PATH="$T/bin:$PATH" MNT=$M bash -c 'source "$1"; mnt_holders() { echo "999 fakeholder fd"; }; kill_mnt_procs() { :; }; finish_unmount' _ "$T/funcs.sh" 2>&1); FRC=$?
check "even lazy umount fails: warns with the holders, then the real error, rc 32" '[ $FRC = 32 ] && grep -q "999 fakeholder" <<<"$FO" && grep -q "warning:.*still busy" <<<"$FO"'
# only a lazy unmount works (stub): install is kept, unmounted lazily, LUKS closed, rc 0
cat > "$T/bin/umount" <<'EOF'
#!/bin/sh
echo "umount $*" >> "$STUB_DIR/log"
case " $* " in *" -l "*) exit 0 ;; esac
echo "umount: /mnt: target is busy." >&2; exit 32
EOF
: > "$T/log"
FO=$(PATH="$T/bin:$PATH" STUB_DIR="$T" MNT=$M bash -c 'source "$1"; mnt_holders() { echo "999 fakeholder fd"; }; kill_mnt_procs() { :; }; finish_unmount' _ "$T/funcs.sh" 2>&1); FRC=$?
check "only lazy umount works: warns, unmounts lazily, closes LUKS, rc 0" '[ $FRC = 0 ] && grep -q "unmounted .* lazily" <<<"$FO" && grep -q "umount -R -l" "$T/log" && grep -q "cryptsetup close cryptroot" "$T/log"'

check "Finishing step uses finish_unmount, not a bare umount" 'grep -q "^finish_unmount$" "$S" && ! grep -q "^sync; umount -R" "$S"'
check "release_disk also uses kill_mnt_procs" 'grep -q "^  kill_mnt_procs$" "$S"'
check "script parses" 'bash -n "$S"'

echo "finish-umount-check ok=$ok fails=$fails"; exit $((fails>0))
