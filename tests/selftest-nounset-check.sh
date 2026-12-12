#!/bin/bash
# tests/selftest.sh must not use an unset variable under set -u. VM run 4 (2026-12-12): PR #57 put
# shellcheck disable=SC2034  # OUT/RC/BAD are read inside chk() strings (eval)
# remote_update_checks "$pre" inside common_checks(), where pre is not set yet, and the selftest died
# on first boot. Runs the real common_checks() under set -u with stubbed system commands, in a private
# mount namespace where a fake /var/lib/graphite/repo/graphite.pub makes it take the signed-repo branch
# (needs sudo -n for the namespace only). Also checks statically that every remote_update_checks call
# comes after pre is assigned. No VM.
set -u
R=$(cd "$(dirname "$0")/.." && pwd); ok=0; fails=0
chk() { if eval "$2"; then echo "ok   $1"; ok=$((ok+1)); else echo "FAIL $1"; fails=$((fails+1)); fi; }
S=$R/tests/selftest.sh
if [ "${1:-}" != --inside ]; then
  sudo -n unshare --mount --propagation private bash "$0" --inside; exit $?
fi
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; mkdir -p "$T/bin" "$T/groot/repo"
for c in systemctl pacman pacman-key snapper findmnt lsblk cryptsetup sbctl getent curl graphite id uname df nft journalctl vercmp lspci sleep; do
  printf '#!/bin/sh\nexit 0\n' > "$T/bin/$c"; done
chmod +x "$T/bin"/*
printf '[options]\n[graphite]\nServer = https://repo.example/$arch\nServer = file:///var/lib/graphite/repo\n' > "$T/pacman.conf"
: > "$T/groot/repo/graphite.pub"; echo ABC > "$T/groot/repo/graphite.fpr"
mkdir -p /var/lib/graphite; mount --bind "$T/groot" /var/lib/graphite
FUNCS=$(sed -n '/^remote_update_checks() {/,/^}/p;/^common_checks() {/,/^}/p' "$S")
export T; OUT=$(cd "$T" && PATH="$T/bin:$PATH" ST="$T" bash -uc '
U=tester; fails=0; say() { echo "SELFTEST: $*"; }
check() { if eval "$2" >/dev/null 2>&1; then say "ok   $1"; else say "FAIL $1"; fi; }
sed() { command sed "${@//\/etc\/pacman.conf/$T/pacman.conf}"; }
'"$FUNCS"'
common_checks; echo "COMMON_DONE"') 2>&1; RC=$?
chk "the signed-repo branch of common_checks was reached" '! grep -q "repo unsigned in this build" <<<"$OUT" && grep -q "graphite-keyring installed" <<<"$OUT"'
chk "common_checks runs to the end under set -u" 'grep -q COMMON_DONE <<<"$OUT" && [ $RC = 0 ]'
chk "no unbound variable in common_checks" '! grep -q "unbound variable" <<<"$OUT"'
chk "common_checks keeps the remote-server order check" 'grep -q "remote server listed first" <<<"$OUT"'
chk "common_checks does not run the remote-update check (that belongs after graphite update)" '! grep -q "diag remote update\|pulled the newer\|skip graphite update pull" <<<"$OUT"'
BAD=$(awk '/^remote_update_checks\(\) \{/ {skip=1} skip && /^}/ {skip=0; next} skip {next}
  /^case \$stage in/ {pre=0}
  /^[[:space:]]*pre=\$\(pacman -Q graphite-config/ {pre=1}
  /remote_update_checks "\$pre"/ { if (!pre) print NR }' "$S")
chk "every remote_update_checks call has pre assigned before it" '[ -z "$BAD" ]'
chk "remote_update_checks is still called after graphite update" '[ "$(grep -c "remote_update_checks \"\$pre\"" "$S")" -ge 2 ]'
echo "selftest-nounset-check ok=$ok fails=$fails"; exit $((fails>0))
