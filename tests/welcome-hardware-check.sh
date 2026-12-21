#!/bin/bash
# Welcome wizard (graphite-welcome + backend + Quickshell window) and hardware polish
# (graphite-hardware + graphite-monitor-hotplug). Mocked hyprctl, sbctl, fprintd, systemctl, nmcli,
# avahi-browse, lpinfo, lsusb, pkexec and qs; fake lid/EFI state under GRAPHITE_HW_ROOT.
# No root, no network, no compositor, no real hardware.
set -u
cd "$(dirname "$0")/.." || exit 1
ok=0 fails=0; pass() { echo "ok   $1"; ok=$((ok+1)); }; fail() { echo "FAIL $1"; fails=$((fails+1)); }
check() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }
R=$PWD; B=$R/graphite/bin
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
M=$T/mock; mkdir -p "$M" "$T/home" "$T/run" "$T/hwroot"
export HOME=$T/home XDG_RUNTIME_DIR=$T/run GRAPHITE_PATH=$R/graphite
LOG=$T/calls.log; : > "$LOG"
mk() { printf '#!/bin/bash\necho "MOCK %s $*" >> "%s"\n%s\n' "$1" "$LOG" "$2" > "$M/$1"; chmod +x "$M/$1"; }
export PATH="$M:$PATH" GRAPHITE_WELCOME_BIN=$M GRAPHITE_HW_BIN=$M GRAPHITE_HW_ROOT=$T/hwroot

# ---------------- mocks
mk qs 'sleep 30'
mk setsid 'shift 2>/dev/null; [ "${1:-}" = -f ] && shift; "$@" >/dev/null 2>&1 &'
mk graphite-theme 'case $1 in set) echo "$2" > "$HOME/.config/graphite/theme"; echo "theme: $2";; esac'
mk graphite-store 'exit 0'
mk graphite-settings 'exit 0'
mk kitty 'exit 0'
mk nmcli 'case "$*" in *"general"*) echo "connected:full";; *"TYPE,STATE,CONNECTION"*) echo "wifi:connected:HomeNet"; echo "ethernet:unavailable:";; *"WIFI"*) echo enabled;; *"TYPE"*) echo wifi; echo ethernet;; esac'
mk powerprofilesctl 'echo balanced'
mk lspci 'echo "00:02.0 \"VGA compatible controller\" \"Intel Corporation\" \"UHD Graphics\""'
mk systemctl 'u=${3:-$2}; case $1 in is-active) [ -f "$MOCKSTATE/$u.active" ] && echo active || { echo inactive; exit 3; };; is-enabled) [ -f "$MOCKSTATE/$u.enabled" ] && echo enabled || { echo disabled; exit 1; };; esac'
mk pkexec 'exit ${PKEXEC_RC:-0}'
mk lpstat 'echo HP_Laser'
mk avahi-browse 'echo "=;eth0;IPv4;Office\\032Printer;_ipp._tcp;local;printer.local;192.168.1.50;631;"'
mk lpinfo 'echo "network ipp"; echo "direct usb://HP/LaserJet"'
mk lsusb 'if [ -n "${FP_USB:-}" ]; then echo "Bus 001 Device 004: ID 06cb:00bd Synaptics, Inc. Prometheus Fingerprint Reader"; else echo "Bus 001 Device 002: ID 1234:5678 Logitech Mouse"; fi'
mk fprintd-list 'if [ -n "${FP_NONE:-}" ]; then echo "No devices available"; exit 1; fi; echo "found 1 devices"; echo "Fingerprints for user x on Synaptics:"; [ -n "${FP_ENROLLED:-}" ] && echo " - #0: right-index-finger"; exit 0'
mk sbctl 'printf "Installed:\t✓ sbctl is installed\nSetup Mode:\t✗ Enabled\nSecure Boot:\t✓ Enabled\n"'
mk hyprctl 'if [[ ${1:-} == keyword ]]; then echo ok; else cat "$MOCKSTATE/monitors.json"; fi'
export MOCKSTATE=$T/state; mkdir -p "$MOCKSTATE"

# ================= Welcome backend
WB=$B/graphite-welcome-backend
mkdir -p "$HOME/.config/graphite"; echo graphite-nord > "$HOME/.config/graphite/theme"
out=$(python3 "$WB" status --json); rc=$?
check "welcome status --json: ok JSON with done/network/displays/theme/gpu/snapper/printers/fingerprint/secureboot" \
  '[[ $rc == 0 ]] && python3 -c "import json,sys; d=json.loads(sys.argv[1]); assert d[\"ok\"] and d[\"done\"] is False; [d[k] for k in (\"network\",\"displays\",\"theme\",\"gpu\",\"power\",\"snapper\",\"printers\",\"fingerprint\",\"secureboot\")]; assert d[\"network\"][\"connected\"] and d[\"theme\"][\"current\"]==\"graphite-nord\"; assert \"graphite-teal\" in d[\"theme\"][\"available\"]" "$out"'
out=$(python3 "$WB" status)
check "welcome status (no --json) prints the same JSON" 'python3 -c "import json,sys; json.loads(sys.argv[1])" "$out"'
python3 "$WB" complete --dont-show-again >/dev/null; check "complete --dont-show-again writes ~/.config/graphite/welcome-done" '[[ -f $HOME/.config/graphite/welcome-done ]]'
check "status reports done=true after complete" 'python3 "$WB" status --json | grep -q "\"done\": true"'
python3 "$WB" reset >/dev/null; check "reset removes the marker" '[[ ! -f $HOME/.config/graphite/welcome-done ]]'
python3 "$WB" complete >/dev/null; check "complete (no flag) writes the marker" '[[ -f $HOME/.config/graphite/welcome-done ]]'
python3 "$WB" reset >/dev/null
out=$(python3 "$WB" set-theme graphite-teal); rc=$?
check "set-theme valid preset delegates to graphite-theme set" '[[ $rc == 0 ]] && grep -q "MOCK graphite-theme set graphite-teal" "$LOG" && [[ $(cat "$HOME/.config/graphite/theme") == graphite-teal ]]'
for bad in '../../etc' 'no-such-theme' 'Graphite-Teal' 'a;id' '$(id)' 'x|y' '-h' ''; do
  : > "$LOG"; python3 "$WB" set-theme "$bad" >/dev/null 2>&1; rc=$?
  check "set-theme rejects bad preset '$bad' (exit 2, graphite-theme not called)" '[[ $rc == 2 ]] && ! grep -q "MOCK graphite-theme" "$LOG"'
done
python3 "$WB" set-theme >/dev/null 2>&1; check "set-theme without preset rejected" '[[ $? == 2 ]]'
for app in store settings backups displays hardware; do
  out=$(python3 "$WB" open-app $app); rc=$?
  check "open-app $app launches the tool (ok JSON)" '[[ $rc == 0 ]] && grep -q "\"ok\": true" <<<"$out"'
done
sleep 0.3
check "open-app store -> graphite-store, settings/backups -> graphite-settings" 'grep -q "MOCK graphite-store" "$LOG" && [[ $(grep -c "MOCK graphite-settings" "$LOG") -ge 2 ]]'
for bad in 'terminal' 'store;id' '../store' 'STORE'; do
  python3 "$WB" open-app "$bad" >/dev/null 2>&1; check "open-app rejects '$bad'" '[[ $? == 2 ]]'
done
python3 "$WB" open-app >/dev/null 2>&1; check "open-app without name rejected" '[[ $? == 2 ]]'
for bad in 'frobnicate' 'status --evil' 'complete --yes' 'reset now' '; rm -rf /'; do
  python3 "$WB" $bad >/dev/null 2>&1; check "welcome backend rejects '$bad'" '[[ $? == 2 ]]'
done
check "welcome backend never uses a shell (no shell=True, no os.system)" '! grep -Eq "shell *= *True|os\.system|os\.popen" "$WB"'

# ================= launcher + --autostart logic
WL=$B/graphite-welcome
qs_running() { pgrep -f 'qs -c graphite-welcome' >/dev/null; }
stop_qs() { pkill -f 'qs -c graphite-welcome' 2>/dev/null; sleep 0.2; }
rm -f "$HOME/.config/graphite/firstboot-done" "$HOME/.config/graphite/welcome-done"
out=$(bash "$WL" --autostart); rc=$?
check "--autostart waits while the guided first-boot setup is unfinished (exit 0, no window)" '[[ $rc == 0 && -z $out ]] && ! qs_running'
touch "$HOME/.config/graphite/firstboot-done"
bash "$WL" --autostart; sleep 0.5
check "--autostart opens the wizard when not done and first-boot setup finished" 'qs_running'
stop_qs
touch "$HOME/.config/graphite/welcome-done"
out=$(bash "$WL" --autostart); rc=$?; sleep 0.3
check "--autostart exits 0 quietly when welcome-done exists" '[[ $rc == 0 && -z $out ]] && ! qs_running'
bash "$WL" open; sleep 0.5
check "plain open always opens the wizard (even when done)" 'qs_running'
stop_qs
check "launcher copies Colors.qml from the bar and shell.qml from skel when missing" 'mkdir -p "$HOME/.config/quickshell/graphite-bar"; echo x > "$HOME/.config/quickshell/graphite-bar/Colors.qml"; bash "$WL" open; sleep 0.3; [[ -f $HOME/.config/quickshell/graphite-welcome/Colors.qml ]]'
stop_qs
check "status/reset/complete" 'bash "$WL" status | grep -q "welcome=done" && bash "$WL" reset >/dev/null && bash "$WL" status | grep -q pending && bash "$WL" complete >/dev/null && [[ -f $HOME/.config/graphite/welcome-done ]]'
bash "$WL" 'open;id' >/dev/null 2>&1; check "launcher rejects unknown argument" '[[ $? == 2 ]]'
bash "$WL" status-json | python3 -c 'import json,sys; json.load(sys.stdin)' && pass "launcher status-json passes through to the backend" || fail "launcher status-json"
check "launcher never uses pkill -x qs" '! grep -q "pkill -x qs" "$WL"'
rm -f "$HOME/.config/graphite/welcome-done"

# ================= QML structure
Q=$R/graphite/config/quickshell/graphite-welcome/shell.qml
check "QML: 5 steps (Welcome, Network & Display, Theme & Look, Hardware & Safety, Apps & Backups)" \
  'grep -q "readonly property var steps: \[\"Welcome\", \"Network & Display\", \"Theme & Look\", \"Hardware & Safety\", \"Apps & Backups\"\]" "$Q" && for i in 0 1 2 3 4; do grep -q "root.step === $i" "$Q"; done'
check "QML: step indicator, Back / Next / Skip / Finish buttons" 'grep -q "step indicator" "$Q" && grep -q "label: \"Back\"" "$Q" && grep -q "\"Next\" : \"Finish\"" "$Q" && grep -q "label: \"Skip\"" "$Q"'
check "QML: Design 3 logo switches light/dark by background lightness" 'grep -q "graphiteos-light.svg" "$Q" && grep -q "graphiteos.svg" "$Q" && grep -q "hslLightness > 0.5" "$Q"'
check "QML: uses Colors theme tokens" 'grep -q "Colors.background" "$Q" && grep -q "Colors.accent" "$Q" && grep -q "Colors.foreground" "$Q"'
check "QML: Don't show on next login checkbox" 'grep -q "Don.t show on next login" "$Q"'
check "QML: theme preset switcher calls set-theme" 'grep -q "\"set-theme\"" "$Q"'
check "QML: hardware pills - Graphics, Power, Snapshots, Printers, Fingerprint, Secure Boot" 'for p in Graphics Power Snapshots Printers Fingerprint "Secure Boot"; do grep -q "title: \"$p\"" "$Q" || exit 1; done'
check "QML: Store / Settings / Backups buttons" 'grep -q "\"open-app\", \"store\"" "$Q" && grep -q "\"open-app\", \"settings\"" "$Q" && grep -q "\"open-app\", \"backups\"" "$Q"'
check "QML: window title Welcome to Graphite" 'grep -q "title: \"Welcome to Graphite\"" "$Q"'
check "QML: balanced braces" 'python3 -c "import sys; s=open(sys.argv[1]).read(); sys.exit(s.count(chr(123)) != s.count(chr(125)))" "$Q"'
check "no forbidden pkill -x qs / pgrep -x qs in new files" '! grep -Eq "(pkill|pgrep) -x qs" "$WL" "$Q" "$B/graphite-monitor-hotplug"'
if command -v qmllint >/dev/null; then qmllint "$Q" >/dev/null 2>&1 && pass "qmllint clean" || echo "note qmllint reported issues (may lack Quickshell imports)"; fi

# ================= theme + CLI + autostart wiring
check "graphite-theme writes Colors.qml for graphite-welcome" 'grep -q "quickshell/graphite-welcome/Colors.qml" "$B/graphite-theme"'
TH=$(mktemp -d); HOME=$TH GRAPHITE_PATH=$R/graphite bash "$B/graphite-theme" set graphite-light >/dev/null 2>&1
check "graphite-theme set renders graphite-welcome/Colors.qml" '[[ -s $TH/.config/quickshell/graphite-welcome/Colors.qml ]] && grep -q "background" "$TH/.config/quickshell/graphite-welcome/Colors.qml"'
HOME=$T/home
check "hyprland.conf + lua autostart start the wizard with --autostart and the hotplug helper" \
  'grep -q "^exec-once = graphite-welcome --autostart" graphite/config/hypr/hyprland.conf && grep -q "^exec-once = graphite-monitor-hotplug" graphite/config/hypr/hyprland.conf && grep -q "run graphite-welcome --autostart" "$B/graphite-hypr-autostart" && grep -q "run graphite-monitor-hotplug" "$B/graphite-hypr-autostart"'
check "graphite welcome dispatches to graphite-welcome" 'grep -q "^  welcome) graphite-welcome" "$B/graphite"'
check "graphite hardware dispatches to graphite-hardware" 'grep -q "^  hardware)" "$B/graphite" && bash "$B/graphite" hardware --help | grep -q "graphite-hardware"'
check "graphite help lists welcome + hardware" 'bash "$B/graphite" help | grep -q "welcome \[open" && bash "$B/graphite" help | grep -q "hardware status"'
check "desktop entry + XDG autostart entry (Exec=graphite-welcome --autostart)" 'grep -q "^Exec=graphite-welcome$" graphite/assets/applications/graphite-welcome.desktop && grep -q "^Exec=graphite-welcome --autostart$" graphite/assets/autostart/graphite-welcome.desktop'
check "PKGBUILD pkgrel >= 42 and installs desktop + autostart entries" '[[ $(sed -n "s/^pkgrel=//p" graphite/pkgs/graphite-config/PKGBUILD) -ge 42 ]] && grep -q "usr/share/applications/graphite-welcome.desktop" graphite/pkgs/graphite-config/PKGBUILD && grep -q "etc/xdg/autostart/graphite-welcome.desktop" graphite/pkgs/graphite-config/PKGBUILD'
check "migration for existing users exists and starts with an echo" '[[ -f graphite/migrations/1798200000.sh ]] && sed -n 2p graphite/migrations/1798200000.sh | grep -q "^echo "'
for p in cups nss-mdns avahi fprintd sbctl; do check "base.txt has $p (one per line)" 'grep -qx "$p" graphite/packages/base.txt'; done

# ================= hardware: printers
HW=$B/graphite-hardware
NS=$T/hwroot/etc; mkdir -p "$NS"
printf 'hosts: mymachines resolve [!UNAVAIL=return] files myhostname dns\n' > "$NS/nsswitch.conf"
out=$(python3 "$HW" printers status --json)
check "printers status: CUPS/Avahi inactive, mdns missing reported" 'grep -q "CUPS not running" <<<"$out" && grep -q "\"configured\": false" <<<"$out"'
: > "$LOG"; out=$(python3 "$HW" printers enable --dry-run); rc=$?
check "printers enable --dry-run prints pkexec systemctl commands and runs nothing" '[[ $rc == 0 ]] && grep -q "pkexec systemctl enable --now cups.socket" <<<"$out" && grep -q "avahi-daemon" <<<"$out" && ! grep -q "MOCK pkexec" "$LOG" && grep -q "mdns_minimal" <<<"$out"'
out=$(python3 "$HW" printers enable); rc=$?
check "printers enable runs pkexec systemctl enable --now" '[[ $rc == 0 ]] && grep -q "MOCK pkexec systemctl enable --now cups.socket" "$LOG" && grep -q "MOCK pkexec systemctl enable --now avahi-daemon.service" "$LOG"'
export PKEXEC_RC=126; out=$(python3 "$HW" printers enable); rc=$?
check "printers enable reports failure when pkexec is cancelled" '[[ $rc == 1 ]] && grep -q "\"ok\": false" <<<"$out"'
touch "$MOCKSTATE/cups.socket.active" "$MOCKSTATE/avahi-daemon.service.active"
printf 'hosts: mymachines mdns_minimal [NOTFOUND=return] resolve [!UNAVAIL=return] files myhostname dns\n' > "$NS/nsswitch.conf"
out=$(python3 "$HW" printers status --json)
check "printers status: ready when CUPS + Avahi active and mdns_minimal configured" 'grep -q "\"ready\": true" <<<"$out" && grep -q "HP_Laser" <<<"$out"'
out=$(python3 "$HW" printers discover)
check "printers discover lists avahi network printers + lpinfo devices" 'grep -q "Office Printer" <<<"$out" && grep -q "192.168.1.50" <<<"$out" && grep -q "usb://HP/LaserJet" <<<"$out"'

# ================= hardware: fingerprint
out=$(FP_NONE=1 python3 "$HW" fingerprint status --json)
check "fingerprint status: no reader when fprintd says none and lsusb has none" 'grep -q "No fingerprint reader detected" <<<"$out"'
out=$(FP_NONE=1 FP_USB=1 python3 "$HW" fingerprint status --json)
check "fingerprint status: reader seen by lsusb" 'grep -q "Synaptics" <<<"$out"'
out=$(FP_ENROLLED=1 python3 "$HW" fingerprint status --json)
check "fingerprint status: enrolled finger listed" 'grep -q "right-index-finger" <<<"$out"'
mkdir -p "$T/hwroot/etc/pam.d"; echo 'auth sufficient pam_fprintd.so' > "$T/hwroot/etc/pam.d/sudo"; cp "$T/hwroot/etc/pam.d/sudo" "$T/pam.before"
out=$(python3 "$HW" fingerprint status); check "fingerprint status reports PAM files using pam_fprintd" 'grep -q "PAM: sudo" <<<"$out"'
out=$(FP_ENROLLED=1 python3 "$HW" fingerprint list </dev/null); check "fingerprint list" 'grep -q "right-index-finger" <<<"$out"'
out=$(python3 "$HW" fingerprint enroll </dev/null); rc=$?
check "fingerprint enroll without a terminal only explains the interactive command" '[[ $rc == 0 ]] && grep -q "fprintd-enroll" <<<"$out"'
out=$(FP_NONE=1 python3 "$HW" fingerprint verify </dev/null); rc=$?
check "fingerprint verify fails cleanly with no reader" '[[ $rc == 1 ]]'
check "fingerprint never modifies /etc/pam.d" 'cmp -s "$T/hwroot/etc/pam.d/sudo" "$T/pam.before" && ! grep -Eq "open\(.*pam.d.*, *[\"'\'']w|/etc/pam.d.*write" "$HW"'

# ================= hardware: secure boot
EF=$T/hwroot/sys/firmware/efi/efivars; mkdir -p "$EF"
printf '\x06\x00\x00\x00\x01' > "$EF/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c"
printf '\x06\x00\x00\x00\x00' > "$EF/SetupMode-8be4df61-93ca-11d2-aa0d-00e098032b8c"
out=$(python3 "$HW" secureboot status --json)
check "secureboot status: UEFI, enabled, not setup mode, sbctl output" 'grep -q "\"enabled\": true" <<<"$out" && grep -q "\"setup_mode\": false" <<<"$out" && grep -q "sbctl is installed" <<<"$out"'
out=$(python3 "$HW" secureboot status); check "secureboot status text" '[[ $out == "Secure Boot enabled" ]]'
: > "$LOG"; out=$(python3 "$HW" secureboot setup-plan); rc=$?
check "secureboot setup-plan prints create-keys, enroll-keys --microsoft, sign-all + warnings, runs nothing" \
  '[[ $rc == 0 ]] && grep -q "sbctl create-keys" <<<"$out" && grep -q "sbctl enroll-keys --microsoft" <<<"$out" && grep -q "sbctl sign-all" <<<"$out" && grep -q "Warnings" <<<"$out" && grep -q "never creates or enrolls" <<<"$out" && ! grep -Eq "MOCK (sbctl (create|enroll|sign)|pkexec)" "$LOG"'
mv "$T/hwroot/sys/firmware/efi" "$T/hwroot/sys/firmware/efi.off"
out=$(python3 "$HW" secureboot status); check "secureboot status: legacy BIOS" 'grep -q "Legacy BIOS" <<<"$out"'
out=$(python3 "$HW" secureboot setup-plan); check "setup-plan warns on legacy BIOS" 'grep -q "legacy BIOS mode" <<<"$out"'
mv "$T/hwroot/sys/firmware/efi.off" "$T/hwroot/sys/firmware/efi"

# ================= hardware: monitors / clamshell
LID=$T/hwroot/proc/acpi/button/lid/LID0; mkdir -p "$LID"
lid() { echo "state:      $1" > "$LID/state"; }
mons() { echo "$1" > "$MOCKSTATE/monitors.json"; }
LAPTOP_ONLY='[{"name":"eDP-1","disabled":false,"width":1920,"height":1080,"refreshRate":60,"scale":1}]'
DOCK_OPEN='[{"name":"eDP-1","disabled":false,"width":1920,"height":1080,"refreshRate":60,"scale":1},{"name":"DP-2","disabled":false,"width":2560,"height":1440,"refreshRate":75,"scale":1}]'
DOCK_OFF='[{"name":"eDP-1","disabled":true,"width":1920,"height":1080,"refreshRate":60,"scale":1},{"name":"DP-2","disabled":false,"width":2560,"height":1440,"refreshRate":75,"scale":1}]'
SF=$HOME/.local/state/graphite/dock-disabled
out=$(python3 "$HW" monitors status --json); check "monitors status lists monitors" 'grep -q "eDP-1" <<<"$(mons "$LAPTOP_ONLY"; python3 "$HW" monitors status --json)"'
lid closed; mons "$LAPTOP_ONLY"; : > "$LOG"
out=$(python3 "$HW" monitors apply-dock); rc=$?
check "SAFETY lid closed + no external monitor: eDP stays on (nothing disabled)" '[[ $rc == 0 ]] && ! grep -q "disable" "$LOG" && grep -q "\"mode\": \"normal\"" <<<"$out"'
lid closed; mons "$DOCK_OPEN"; : > "$LOG"
out=$(python3 "$HW" monitors apply-dock)
check "lid closed + external monitor: internal eDP disabled, remembered" 'grep -q "MOCK hyprctl keyword monitor eDP-1,disable" "$LOG" && grep -qx "eDP-1" "$SF" && grep -q "clamshell" <<<"$out"'
lid closed; mons "$DOCK_OFF"; : > "$LOG"
python3 "$HW" monitors apply-dock >/dev/null
check "already clamshelled: no repeated disable" '! grep -q "keyword" "$LOG"'
mons '[{"name":"eDP-1","disabled":true,"width":1920,"height":1080,"refreshRate":60,"scale":1}]'; : > "$LOG"
python3 "$HW" monitors apply-dock >/dev/null
check "SAFETY external disconnected while lid closed: eDP re-enabled" 'grep -q "MOCK hyprctl keyword monitor eDP-1,preferred,auto,1" "$LOG" && [[ ! -s $SF ]]'
lid closed; mons "$DOCK_OPEN"; python3 "$HW" monitors apply-dock >/dev/null
lid open; mons "$DOCK_OFF"; : > "$LOG"
python3 "$HW" monitors apply-dock >/dev/null
check "lid opened again with dock: eDP re-enabled" 'grep -q "MOCK hyprctl keyword monitor eDP-1,preferred,auto,1" "$LOG"'
lid open; mons "$DOCK_OPEN"; : > "$LOG"
python3 "$HW" monitors apply-dock >/dev/null
check "lid open + dock: nothing changes" '! grep -q "keyword" "$LOG"'
rm -rf "$LID"; mons "$DOCK_OPEN"; : > "$LOG"
python3 "$HW" monitors apply-dock >/dev/null
check "desktop (no lid): nothing disabled" '! grep -q "disable" "$LOG"'
mkdir -p "$LID"; lid closed; mons "$DOCK_OPEN"; : > "$LOG"
out=$(python3 "$HW" monitors apply-dock --dry-run)
check "apply-dock --dry-run prints the command, runs nothing" 'grep -q "hyprctl keyword monitor eDP-1,disable" <<<"$out" && ! grep -q "keyword" "$LOG"'
mons '[{"name":"eDP-1; rm -rf /","disabled":false},{"name":"DP-1","disabled":false}]'
out=$(python3 "$HW" monitors status --json); check "monitor names with shell characters are ignored" '! grep -q "rm -rf" <<<"$out"'

# ================= unified status + bad args
out=$(python3 "$HW" status); check "hardware status text summary" 'grep -q "^Printers:" <<<"$out" && grep -q "^Fingerprint:" <<<"$out" && grep -q "^Secure Boot:" <<<"$out" && grep -q "^Displays:" <<<"$out"'
out=$(python3 "$HW" status --json); check "hardware status --json" 'python3 -c "import json,sys; d=json.loads(sys.argv[1]); [d[k] for k in (\"printers\",\"fingerprint\",\"secureboot\",\"monitors\")]" "$out"'
for bad in 'frob' 'printers frob' 'printers status extra' 'fingerprint pam-enable' 'secureboot enroll' 'secureboot setup' 'monitors disable' 'monitors apply-dock --force' 'status --dry-run' 'printers status --dry-run' ';id' 'status;id' 'printers enable --dry-run;id' '--json'; do
  python3 "$HW" $bad >/dev/null 2>&1; check "hardware rejects '$bad' (exit 2)" '[[ $? == 2 ]]'
done
check "hardware never uses a shell (no shell=True, no os.system)" '! grep -Eq "shell *= *True|os\.system|os\.popen" "$HW"'
check "hardware never enrolls Secure Boot keys" '! grep -Eq "run\(\[.*(create-keys|enroll-keys)" "$HW"'

# ================= hotplug helper
HP=$B/graphite-monitor-hotplug
python3 "$HP" --bogus >/dev/null 2>&1; check "hotplug rejects unknown option" '[[ $? == 2 ]]'
lid closed; mons "$DOCK_OPEN"; : > "$LOG"
python3 "$HP" --once; check "hotplug --once runs apply-dock" 'grep -q "MOCK hyprctl keyword monitor eDP-1,disable" "$LOG"'
python3 - "$HP" "$MOCKSTATE" "$LOG" "$LID" <<'PY'
import json, os, socket, subprocess, sys, tempfile, time
hp, state, log, lid = sys.argv[1:5]
rt = tempfile.mkdtemp(); sig = "test_sig"
os.makedirs(os.path.join(rt, "hypr", sig))
path = os.path.join(rt, "hypr", sig, ".socket2.sock")
srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM); srv.bind(path); srv.listen(1)
env = dict(os.environ, XDG_RUNTIME_DIR=rt, HYPRLAND_INSTANCE_SIGNATURE=sig)
open(log, "w").close()
p = subprocess.Popen([sys.executable, hp], env=env)
try:
    srv.settimeout(10); c, _ = srv.accept()
    time.sleep(0.5)
    def disables(): return open(log).read().count("eDP-1,disable")
    def enables(): return open(log).read().count("eDP-1,preferred")
    base = disables()
    # dock unplugged while lid closed -> eDP must come back
    open(os.path.join(state, "monitors.json"), "w").write('[{"name":"eDP-1","disabled":true}]')
    c.sendall(b"workspace>>2\nmonitorremoved>>DP-2\n")
    time.sleep(3)
    ok1 = enables() >= 1
    # dock plugged, lid closed -> eDP off, burst handled once
    open(os.path.join(state, "monitors.json"), "w").write('[{"name":"eDP-1","disabled":false},{"name":"DP-2","disabled":false}]')
    c.sendall(b"monitoradded>>DP-2\nmonitoraddedv2>>1,DP-2,Dell\n")
    time.sleep(3)
    ok2 = disables() == base + 1
    print("unplug" if ok1 else "no-unplug", "plug" if ok2 else "no-plug", disables() - base)
finally:
    p.terminate(); p.wait(5)
sys.exit(0 if ok1 and ok2 else 1)
PY
check "hotplug: reacts to monitorremoved (eDP back on) and monitoradded burst (eDP off once)" '[[ $? == 0 ]]'

echo "welcome-hardware-check ok=$ok fails=$fails"; exit $((fails>0))
