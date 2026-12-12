#!/bin/bash
# shellcheck disable=SC2034  # S, W, G are used inside check() strings (eval)
# Static live-ISO security check (no VM). Pins the live-session lockdown: no network login
# with empty/root passwords, SSH and docker not started automatically, sudo rule scoped to
# the wheel group, installed-system sudo still asks for a password.
set -u
R=$(cd "$(dirname "$0")/.." && pwd); A=$R/airootfs/etc; ok=0; fails=0
pass() { echo "ok   $1"; ok=$((ok+1)); }
fail() { echo "FAIL $1"; fails=$((fails+1)); }
check() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }
active() { grep -vE '^[[:space:]]*(#|$)' "$1" 2>/dev/null; }

S=$A/ssh/sshd_config.d/10-archiso.conf
check "sshd drop-in forbids empty passwords" 'active "$S" | grep -qxE "PermitEmptyPasswords[[:space:]]+no"'
check "sshd drop-in forbids root password login" 'active "$S" | grep -qxE "PermitRootLogin[[:space:]]+(no|prohibit-password|without-password)"'
check "sshd drop-in does not allow empty passwords or root password login" '! active "$S" | grep -qiE "^(PermitEmptyPasswords[[:space:]]+yes|PermitRootLogin[[:space:]]+yes)"'

W=$A/systemd/system
for u in sshd docker; do
  check "$u.service is not enabled on the live ISO (any target)" '[ -z "$(find "$W"/*.wants -maxdepth 1 \( -name "$u.service" -o -name "$u.socket" \) 2>/dev/null)" ]'
done

check "live user is not in the docker group (group)" '! grep -E "^docker:" "$A/group" | cut -d: -f4 | tr "," "\n" | grep -qx graphite'
check "live user is not in the docker group (gshadow)" '! grep -E "^docker:" "$A/gshadow" | cut -d: -f4 | tr "," "\n" | grep -qx graphite'

G=$A/sudoers.d/g-wheel
check "live sudoers rule is limited to the wheel group" '[ "$(active "$G" | wc -l)" = 1 ] && active "$G" | grep -qE "^%wheel[[:space:]]"'
check "live sudoers file is mode 0440 in profiledef.sh" 'grep -qF "[\"/etc/sudoers.d/g-wheel\"]=\"0:0:440\"" "$R/profiledef.sh"'
check "live user is in wheel (graphite-installer uses sudo -n)" 'grep -E "^wheel:" "$A/group" | cut -d: -f4 | tr "," "\n" | grep -qx graphite'
check "installed-system sudoers asks for a password" '! active "$R/graphite/system/etc/sudoers.d/10-graphite-wheel" | grep -q NOPASSWD'

# graphite-autorun stays dormant unless graphite.autorun= is on the kernel command line
check "graphite-autorun only runs with graphite.autorun= on the kernel command line" 'grep -q "^ConditionKernelCommandLine=graphite.autorun" "$W/graphite-autorun.service"'

echo "live-iso-check ok=$ok fails=$fails"; exit $((fails>0))
