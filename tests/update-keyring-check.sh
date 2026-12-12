#!/bin/bash
# graphite update refreshes archlinux-keyring and graphite-keyring with ONE database sync (milestone 3,
# security 1d): pacman -Sy --needed <installed keyrings>, then pacman -Su with no second -y (no partial
# upgrade from a different sync); a failed keyring step stops the update. Stubs only (no root, no pacman).
set -u
R=$(cd "$(dirname "$0")/.." && pwd); ok=0; fails=0
pass() { echo "ok   $1"; ok=$((ok+1)); }; fail() { echo "FAIL $1"; fails=$((fails+1)); }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; mkdir -p "$T/bin" "$T/home"
printf '#!/bin/sh\necho "sudo $*" >> "$STUB_LOG"\ncase $1 in pacman) exec "$@" ;; esac\nexit 0\n' > "$T/bin/sudo"
cat > "$T/bin/pacman" <<'S'
#!/bin/sh
echo "pacman $*" >> "$STUB_LOG"
if [ "$1" = "-Q" ]; then for k in $HAVE; do [ "$2" = "$k" ] && exit 0; done; exit 1; fi
case " $* " in *" -Sy "*) [ "${KEYFAIL:-0}" = 1 ] && exit 1 ;; esac
exit 0
S
printf '#!/bin/sh\nexit 0\n' > "$T/bin/graphite-migrate"
cat > "$T/bin/rm" <<'S'
#!/bin/sh
for a in "$@"; do case $a in /var/lib/pacman/*) exit 0 ;; esac; done
exec /bin/rm "$@"
S
chmod +x "$T/bin"/*
run() { LOG=$T/log; : > "$LOG"; OUT=$(HOME="$T/home" PATH="$T/bin:$PATH" STUB_LOG="$LOG" GRAPHITE_SNAPPER_CONFIG="$T/none" GRAPHITE_PATH="$R/graphite" bash "$R/graphite/bin/graphite" update --no-news --yes 2>&1); RC=$?; S=$(grep -E '^pacman -S' "$LOG"); }
HAVE="archlinux-keyring graphite-keyring" run
[[ $RC == 0 ]] && pass "update succeeds" || fail "rc=$RC $OUT"
[[ $(grep -c -- '-Sy' <<<"$S") == 1 ]] && pass "exactly one database refresh (-Sy) per update" || fail "refreshes: $S"
grep -q -- '^pacman -Sy --needed --noconfirm archlinux-keyring graphite-keyring$' <<<"$S" && pass "both keyrings refreshed first, in one step" || fail "keyring step: $S"
[[ $(tail -1 <<<"$S") == "pacman -Su --noconfirm" ]] && pass "then -Su against the same databases (no second -y)" || fail "upgrade step: $S"
HAVE="archlinux-keyring" run
grep -q -- '^pacman -Sy --needed --noconfirm archlinux-keyring$' <<<"$S" && [[ $(tail -1 <<<"$S") == "pacman -Su --noconfirm" ]] && pass "archlinux-keyring is refreshed even without graphite-keyring" || fail "arch only: $S"
HAVE="" run
[[ $S == "pacman -Syu --noconfirm" ]] && pass "no keyrings installed: a plain -Syu" || fail "none: $S"
HAVE="archlinux-keyring graphite-keyring" KEYFAIL=1 run
[[ $RC != 0 ]] && ! grep -q -- '-Su' <<<"$S" && pass "keyring step fails: update stops before -Su" || fail "keyfail: rc=$RC $S"
echo "update-keyring-check ok=$ok fails=$fails"; exit $((fails>0))
