#!/bin/bash
# tests/selftest.sh remote_update_checks(): nothing newer on the remote is a skip, a real newer package
# must have been pulled, a stale install fails. Stubbed pacman/vercmp, no VM.
# shellcheck disable=SC2034  # O is read inside chk() strings (eval)
set -u
R=$(cd "$(dirname "$0")/.." && pwd); ok=0; fails=0
chk() { if eval "$2"; then echo "ok   $1"; ok=$((ok+1)); else echo "FAIL $1"; fails=$((fails+1)); fi; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; mkdir "$T/bin"
FN=$(sed -n '/^remote_update_checks() {/,/^}/p' "$R/tests/selftest.sh")
cat > "$T/bin/pacman" <<'S'
#!/bin/bash
case "$1 $2" in
  "-Q graphite-config") echo "graphite-config $INST_CFG";;
  "-Q graphite-keyring") echo "graphite-keyring $INST_KEY";;
  "-Si graphite-config") echo "Version         : $REM_CFG";;
  "-Si graphite-keyring") echo "Version         : $REM_KEY";;
esac
S
cat > "$T/bin/vercmp" <<'S'
#!/bin/bash
[ "$1" = "$2" ] && echo 0 || { [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -1)" = "$1" ] && echo 1 || echo -1; }
S
chmod +x "$T"/bin/*
run() { # pre ; env INST_CFG REM_CFG INST_KEY REM_KEY ; $PCONF = pacman.conf text
  printf '%s\n' "$PCONF" > "$T/pacman.conf"
  PATH="$T/bin:$PATH" bash -c 'fails=0; say() { echo "SELFTEST: $*"; }; check() { if eval "$2" >/dev/null 2>&1; then say "ok   $1"; else say "FAIL $1"; fails=$((fails+1)); fi; }
    sed() { command sed "${@/\/etc\/pacman.conf/$PCONF_FILE}"; }
    '"$FN"'
    remote_update_checks "$1"; echo "fails=$fails"' _ "$1"
}
export PCONF_FILE="$T/pacman.conf"
PCONF=$'[graphite]\nServer = https://repo.example/$arch'
export INST_KEY=1-1 REM_KEY=1-1
export INST_CFG=0.3.0-31 REM_CFG=0.3.0-31; O=$(run 0.3.0-31); chk "remote not newer: skipped, no failure" 'grep -q "^SELFTEST: skip" <<<"$O" && grep -q "fails=0" <<<"$O"'
export INST_CFG=0.3.0-32 REM_CFG=0.3.0-32; O=$(run 0.3.0-31); chk "remote newer and pulled (plain pkgrel bump): passes" 'grep -q "ok   graphite update pulled the newer" <<<"$O" && grep -q "fails=0" <<<"$O"'
export INST_CFG=0.3.0-31 REM_CFG=0.3.0-32; O=$(run 0.3.0-31); chk "remote newer but not pulled: fails" 'grep -q "FAIL graphite update pulled" <<<"$O" && grep -q "fails=1" <<<"$O"'
export INST_CFG=0.3.0-33 REM_CFG=0.3.0-32; O=$(run 0.3.0-31); chk "installed differs from the remote: fails" 'grep -q "FAIL graphite update pulled" <<<"$O"'
export INST_CFG=0.3.0-32 REM_CFG=0.3.0-32 INST_KEY=1-1 REM_KEY=1-2; O=$(run 0.3.0-31); chk "keyring behind the remote: fails" 'grep -q "FAIL graphite-keyring" <<<"$O"'
PCONF=$'[graphite]\nServer = file:///var/lib/graphite/repo'
export INST_CFG=0.3.0-31 REM_CFG=0.3.0-31; O=$(run 0.3.0-31); chk "local-file repo: no remote checks at all" '! grep -q "SELFTEST" <<<"$O" && grep -q "fails=0" <<<"$O"'
echo "selftest-remote-check ok=$ok fails=$fails"; exit $((fails>0))
