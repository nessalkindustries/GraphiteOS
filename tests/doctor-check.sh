#!/bin/bash
# graphite doctor: the security / disk / GPU checks added for alpha hardening, run against stubbed
# shellcheck disable=SC2034  # O is read inside check() strings (eval)
# systemctl, pacman, pacman-conf, df and graphite-gpu (no root, no Arch needed).
set -u
R=$(cd "$(dirname "$0")/.." && pwd); ok=0; fails=0
check() { if eval "$2"; then echo "ok   $1"; ok=$((ok+1)); else echo "FAIL $1"; fails=$((fails+1)); fi; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; mkdir -p "$T/bin" "$T/home/.config/graphite/current"; : > "$T/home/.config/graphite/current/hyprland.conf"
w() { printf '#!/bin/bash\n%s\n' "$2" > "$T/bin/$1"; chmod +x "$T/bin/$1"; }
w systemctl 'case $1 in --failed) exit 0;; is-active) [[ " $* " == *" sshd.service "* ]] && { [ "${STUB_SSHD:-0}" = 1 ]; exit $?; }; exit 0;; *) exit 0;; esac'
w pacman 'case $1 in -Q) shift; for p in "$@"; do case " $STUB_PKGS " in *" $p "*) echo "$p 1-1"; exit 0;; esac; done; exit 1;; esac; exit 0'
w pacman-conf 'echo "${STUB_SIGLEVEL:-Required DatabaseOptional TrustedOnly}"'
w df 'echo Avail; echo "${STUB_AVAIL:-50000000000}"'
w graphite-gpu 'echo "${STUB_GPU:-none}"; [ "${STUB_GPU:-none}" = modern ]'
w id 'echo wheel'
# sudo -k -n true: succeeds only when STUB_NOPASSWD=1 (never calls the real sudo)
w sudo '[ "$1 $2 $3" = "-k -n true" ] && { [ "${STUB_NOPASSWD:-0}" = 1 ]; exit $?; }; exit 1'
mkdir -p "$T/pol"; P=$R/graphite/agent/org.graphiteos.agent.policy
cp "$P" "$T/pol/good.policy"; sed 's#<allow_active>auth_admin</allow_active>#<allow_active>yes</allow_active>#' "$P" > "$T/pol/yes.policy"
D() { env -i PATH="$T/bin:/usr/bin:/bin" HOME="$T/home" GRAPHITE_LIVE_MARKER="$T/no-live" GRAPHITE_AGENT_POLICY="$T/pol/good.policy" "$@" bash "$R/graphite/bin/graphite" doctor 2>&1; }
S="sudo xdg-desktop-portal-hyprland xdg-desktop-portal-gtk"
O=$(D STUB_PKGS="$S"); check "healthy stubbed system: doctor prints the three new checks as ok" 'grep -q "ok    \[graphite\] repo requires package signatures" <<<"$O" && grep -q "ok    at least 2 GiB free" <<<"$O" && grep -q "ok    NVIDIA driver matches" <<<"$O"'
O=$(D STUB_PKGS="$S" STUB_SIGLEVEL="Optional TrustAll"); check "[graphite] with SigLevel Optional TrustAll fails doctor" 'grep -q "FAIL  \[graphite\] repo requires" <<<"$O"'
O=$(D STUB_PKGS="$S" STUB_AVAIL=1000000000); check "under 2 GiB free fails doctor" 'grep -q "FAIL  at least 2 GiB" <<<"$O"'
O=$(D STUB_PKGS="$S nvidia-open" STUB_GPU=legacy); check "open NVIDIA driver on a pre-Turing GPU fails doctor" 'grep -q "FAIL  NVIDIA driver matches" <<<"$O"'
O=$(D STUB_PKGS="$S" STUB_GPU=legacy); check "pre-Turing GPU on nouveau is fine" 'grep -q "ok    NVIDIA driver matches" <<<"$O" && ! grep -q "graphite gpu setup" <<<"$O"'
O=$(D STUB_PKGS="$S" STUB_GPU=modern); check "Turing+ GPU without a driver gets a note (not a failure)" 'grep -q "note  NVIDIA GPU (Turing or newer) without the NVIDIA driver" <<<"$O" && grep -q "ok    NVIDIA driver matches" <<<"$O"'
O=$(D STUB_PKGS="$S nvidia-open" STUB_GPU=modern); check "Turing+ GPU with nvidia-open: no note" '! grep -q "without the NVIDIA driver" <<<"$O"'
O=$(D STUB_PKGS="$S" STUB_SSHD=1); check "running sshd is noted" 'grep -q "note  sshd is running" <<<"$O"'
O=$(D STUB_PKGS="$S"); check "sshd off: no note" '! grep -q "sshd is running" <<<"$O"'
# privilege checks (run as a normal user: sudoers files are unreadable, so ask sudo itself)
if [ "$(id -u)" != 0 ]; then
O=$(D STUB_PKGS="$S" STUB_NOPASSWD=1); check "a NOPASSWD sudo rule for the user fails doctor" 'grep -q "FAIL  sudo requires a password" <<<"$O"'
O=$(D STUB_PKGS="$S"); check "sudo asking for a password passes" 'grep -q "ok    sudo requires a password" <<<"$O"'
fi
O=$(D STUB_PKGS="$S" STUB_NOPASSWD=1 GRAPHITE_LIVE_MARKER="$T"); check "live ISO: passwordless sudo is a note, not a failure" 'grep -q "note  live ISO: sudo is passwordless" <<<"$O" && ! grep -q "FAIL  sudo" <<<"$O"'
O=$(D STUB_PKGS="$S"); check "agent polkit policy with auth_admin passes" 'grep -q "ok    Graphite Agent changes need your password" <<<"$O"'
O=$(D STUB_PKGS="$S" GRAPHITE_AGENT_POLICY="$T/pol/yes.policy"); check "agent polkit policy weakened to yes fails doctor" 'grep -q "FAIL  Graphite Agent changes need your password" <<<"$O"'
echo "doctor-check ok=$ok fails=$fails"; exit $((fails>0))
