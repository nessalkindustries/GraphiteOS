#!/bin/bash
# Milestone 3: Quickshell Settings UI. Exercises graphite-settings-backend (JSON + actions) with
# mocked hyprctl, nmcli, bluetoothctl, wpctl, pw-dump, graphite power, boot-check, snapper, pkexec;
# checks input validation / injection rejection; checks the launcher fallback; and validates the
# Settings QML structurally (balance, imports, panels, no forbidden qs kills). No compositor needed.
set -u
cd "$(dirname "$0")/.." || exit 1
ok=0 fails=0; pass() { echo "ok   $1"; ok=$((ok+1)); }; fail() { echo "FAIL $1"; fails=$((fails+1)); }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
B=graphite/bin/graphite-settings-backend
M="$T/bin"; mkdir -p "$M" "$T/home/.config"
LOG="$T/log"
mk() { printf '#!/bin/bash\n%s\n' "$2" > "$M/$1"; chmod +x "$M/$1"; }

# ---- mocks
mk hyprctl 'echo "hyprctl $*" >> "$MOCK_LOG"
case "$1 $2" in
  "monitors all"|"monitors -j") cat <<J
[{"name":"eDP-1","description":"BOE panel","width":1920,"height":1080,"refreshRate":60.0,"x":0,"y":0,"scale":1.0,"disabled":false,"availableModes":["1920x1080@60.00Hz","1280x720@60.00Hz"]},
 {"name":"DP-2","description":"Dell U2720Q","width":3840,"height":2160,"refreshRate":59.997,"x":1920,"y":0,"scale":1.5,"disabled":false,"availableModes":["3840x2160@59.997Hz","2560x1440@59.95Hz"]}]
J
  ;;
  *) echo ok ;;
esac'
mk graphite-hypr-config 'echo hyprlang'
mk nmcli 'echo "nmcli $*" >> "$MOCK_LOG"
case "$*" in
  "radio wifi") echo enabled ;;
  "radio wifi on"|"radio wifi off") ;;
  "-t -f DEVICE,TYPE,STATE dev") printf "wlan0:wifi:connected\\neth0:ethernet:unavailable\\n" ;;
  *"dev wifi list"*) printf "*:HomeNet:82:WPA2\\n:Cafe\\\\:Free:55:\\n:Office:40:WPA2 802.1X\\n:HomeNet:70:WPA2\\n" ;;
  "-t -f NAME,TYPE connection show") printf "HomeNet:802-11-wireless\\nOldNet:802-11-wireless\\nWired:802-3-ethernet\\n" ;;
  "-t -f UUID,NAME,TYPE connection show") printf "11111111-1111-1111-1111-111111111111:HomeNet:802-11-wireless\\n22222222-2222-2222-2222-222222222222:OldNet:802-11-wireless\\n" ;;
  --passwd-file*) f=$2; echo "pwfile mode $(stat -c %a "$f") content $(cat "$f")" >> "$MOCK_LOG"; echo connected ;;
  "connection delete uuid "*) ;;
  *fail*) exit 1 ;;
esac'
mk bluetoothctl 'args="$*"; echo "bluetoothctl $args" >> "$MOCK_LOG"
case "$args" in
  show) printf "Controller AA:BB:CC:DD:EE:FF (public)\\n\\tName: graphite\\n\\tPowered: %s\\n" "$(cat "$MOCK_BT_POWER" 2>/dev/null || echo yes)" ;;
  "power on") echo yes > "$MOCK_BT_POWER" ;;
  "power off") echo no > "$MOCK_BT_POWER" ;;
  "devices Paired"|paired-devices) echo "Device 11:22:33:44:55:66 Headphones" ;;
  devices) printf "Device 11:22:33:44:55:66 Headphones\\nDevice 77:88:99:AA:BB:CC Mouse\\n" ;;
  "info "*) printf "Device X\\n\\tPaired: yes\\n\\tConnected: no\\n\\tIcon: audio-headset\\n" ;;
  "pair "*) echo "Pairing successful" ;;
  "connect "*) echo "Connection successful" ;;
  "disconnect "*) echo "Successful disconnected" ;;
  "remove "*) echo "Device has been removed" ;;
esac'
mk pw-dump 'cat <<J
[{"id": 40, "type": "PipeWire:Interface:Node", "info": {"props": {"media.class": "Audio/Sink", "node.description": "Speakers", "node.name": "alsa.spk", "object.serial": 40}}},
 {"id": 55, "type": "PipeWire:Interface:Node", "info": {"props": {"media.class": "Audio/Sink", "node.description": "HDMI", "node.name": "alsa.hdmi", "object.serial": 55}}},
 {"id": 60, "type": "PipeWire:Interface:Node", "info": {"props": {"media.class": "Audio/Source", "node.description": "Mic", "node.name": "alsa.mic", "object.serial": 60}}},
 {"id": 70, "type": "PipeWire:Interface:Node", "info": {"props": {"media.class": "Video/Source"}}}]
J'
mk wpctl 'echo "wpctl $*" >> "$MOCK_LOG"
case "$1" in
  inspect) echo "  * object.serial = \"40\"" ;;
  get-volume) echo "Volume: 0.42" ;;
esac'
mk snapper 'printf " # | Type   | Date | Description\\n---+--------+------+----\\n 0 | single |      | current\\n 3 | pre    | 2026-12-20 10:00 | graphite update\\n 4 | post   | 2026-12-20 10:05 | graphite update\\n"'
mk pkexec 'echo "pkexec $*" >> "$MOCK_LOG"; echo "Rolled back"'
mk checkupdates 'printf "linux 6.12.1-1 -> 6.12.2-1\\nmesa 1:24.0-1 -> 1:24.1-1\\n"'
mk graphite-power 'echo "graphite-power $*" >> "$MOCK_LOG"
case "$1 ${2:-}" in
  "status ") printf "profile:     balanced\\nmachine:     laptop\\nbattery:     BAT0 77%% (Discharging)\\ngpu:         hybrid (Intel/AMD + NVIDIA)\\nlid:         close -> suspend\\n" ;;
  "profiles ") printf "  performance:\\n* balanced:\\n  power-saver:\\n" ;;
  "profile "*) [[ $2 == performance || $2 == balanced || $2 == power-saver ]] || exit 2; echo "power profile: $2" ;;
esac'
mk graphite-boot-check 'printf "boot:            installed root (subvolume @)\\nroot writable:   yes\\nlast update:     failed (boot attempts since: 1), finished 2026-12-20\\nundo snapshot:   #3\\nhealth now:      ok\\n"'

export MOCK_LOG="$LOG" MOCK_BT_POWER="$T/btpower"
mkdir -p "$T/sys/class/power_supply/BAT0"
echo Battery > "$T/sys/class/power_supply/BAT0/type"; echo 77 > "$T/sys/class/power_supply/BAT0/capacity"; echo Discharging > "$T/sys/class/power_supply/BAT0/status"
b() { : > "$LOG"; HOME=$T/home XDG_CONFIG_HOME=$T/home/.config PATH=$M:$PATH GRAPHITE_SYSFS=$T/sys \
      GRAPHITE_SETTINGS_POWER=$M/graphite-power GRAPHITE_SETTINGS_GRAPHITE=$M/graphite-cli GRAPHITE_SETTINGS_BOOTCHECK=$M/graphite-boot-check \
      bash "$B" "$@" 2>"$T/err"; }
mk graphite-cli 'echo "graphite $*"; '
js() { python3 -c 'import json,sys
d=json.load(sys.stdin)
expr=sys.argv[1]
sys.exit(0 if eval(expr, {"d": d}) else 1)' "$1"; }
chk() { local name=$1 expr=$2; shift 2; local out; out=$(b "$@"); if js "$expr" <<<"$out"; then pass "$name"; else fail "$name: $out"; fi; }
rejects() { local name=$1; shift; local out rc; out=$(b "$@"); rc=$?; if [[ $rc == 2 ]] && js 'd["ok"] is False' <<<"$out"; then pass "$name"; else fail "$name (rc=$rc): $out"; fi; }

# ---- JSON validity of every read command
for c in displays wifi bluetooth audio power updates update-check about; do
  out=$(b $c); python3 -c 'import json,sys; json.load(sys.stdin)' <<<"$out" && pass "$c prints valid JSON" || fail "$c JSON: $out"
done

# ---- displays
chk "displays lists both monitors" 'len(d["monitors"]) == 2 and d["available"]' displays
chk "displays strips Hz from modes" 'd["monitors"][0]["modes"] == ["1920x1080@60.00", "1280x720@60.00"]' displays
chk "display-set saves a rule" 'd["ok"] and d["mode"] == "2560x1440@59.95"' display-set DP-2 2560x1440@59.95 1920x0 1.5
grep -qx 'monitor = DP-2,2560x1440@59.95,1920x0,1.5' "$T/home/.config/graphite/monitors.conf" && pass "rule stored in monitors.conf" || fail "store: $(cat "$T/home/.config/graphite/monitors.conf" 2>&1)"
grep -q '^# >>> graphite displays >>>$' "$T/home/.config/graphite/settings.conf" && grep -qx 'monitor = DP-2,2560x1440@59.95,1920x0,1.5' "$T/home/.config/graphite/settings.conf" && pass "rule persisted in settings.conf (sourced by hyprland.conf)" || fail "settings.conf: $(cat "$T/home/.config/graphite/settings.conf")"
grep -q 'hl.monitor({ output = "DP-2", mode = "2560x1440@59.95", position = "1920x0", scale = 1.5 })' "$T/home/.config/graphite/settings.lua" && pass "rule persisted in settings.lua (Hyprland 0.57+)" || fail "settings.lua: $(cat "$T/home/.config/graphite/settings.lua")"
grep -q 'hyprctl keyword monitor DP-2,2560x1440@59.95,1920x0,1.5' "$LOG" && pass "rule applied live with hyprctl keyword" || fail "live apply: $(cat "$LOG")"
b display-set eDP-1 preferred auto auto >/dev/null
[[ $(grep -c '^monitor = ' "$T/home/.config/graphite/monitors.conf") == 2 ]] && pass "second display rule added" || fail "second rule"
b display-set DP-2 preferred auto 2 >/dev/null
[[ $(grep -c '^monitor = DP-2' "$T/home/.config/graphite/monitors.conf") == 1 ]] && pass "re-setting a display replaces its rule" || fail "replace"
HOME=$T/home PATH=$M:$PATH bash graphite/bin/graphite-settings set kb_layout de >/dev/null 2>&1
grep -qx 'monitor = DP-2,preferred,auto,2' "$T/home/.config/graphite/settings.conf" && grep -q 'hl.monitor({ output = "DP-2"' "$T/home/.config/graphite/settings.lua" && pass "graphite-settings set keeps the per-display block" || fail "block lost: $(cat "$T/home/.config/graphite/settings.conf")"
chk "displays reports the saved rule" 'd["monitors"][1]["saved"]["scale"] == "2"' displays
b display-set eDP-1 preferred auto 1 disabled >/dev/null
grep -qx 'monitor = eDP-1,disable' "$T/home/.config/graphite/monitors.conf" && pass "display can be disabled" || fail "disable"
b display-reset DP-2 >/dev/null
! grep -q 'DP-2' "$T/home/.config/graphite/settings.conf" && pass "display-reset OUTPUT removes that rule" || fail "reset one"
b display-reset >/dev/null
! grep -q 'graphite displays' "$T/home/.config/graphite/settings.conf" && ! grep -q 'graphite displays' "$T/home/.config/graphite/settings.lua" && pass "display-reset removes all rules" || fail "reset all"
rejects "display-set rejects shell metacharacters in output" display-set 'DP-1;touch /tmp/x' preferred auto 1
rejects "display-set rejects a bad mode" display-set DP-1 '1920x1080;id' auto 1
rejects "display-set rejects a bad position" display-set DP-1 preferred '0x0,disable' 1
rejects "display-set rejects scale > 3" display-set DP-1 preferred auto 4
rejects "display-set rejects scale 0" display-set DP-1 preferred auto 0
rejects "display-set rejects non-numeric scale" display-set DP-1 preferred auto '1$(id)'
rejects "display-reset rejects a bad output" display-reset '../../etc'

# ---- wifi
chk "wifi lists unique networks, connected first" 'd["available"] and [n["ssid"] for n in d["networks"]] == ["HomeNet", "Cafe:Free", "Office"]' wifi
chk "wifi marks saved + in use + enterprise" 'd["networks"][0]["saved"] and d["networks"][0]["in_use"] and d["networks"][2]["enterprise"] and d["connected"] == "HomeNet"' wifi
chk "wifi lists saved networks out of range" '{"ssid": "OldNet", "visible": False} in d["saved"]' wifi
chk "wifi --rescan asks nmcli to rescan" 'd["ok"]' wifi --rescan
grep -q 'dev wifi list --rescan yes' "$LOG" && pass "rescan flag passed" || fail "rescan: $(cat "$LOG")"
out=$(printf 'sup3rSecretPw\n' | HOME=$T/home XDG_CONFIG_HOME=$T/home/.config PATH=$M:$PATH bash "$B" wifi-connect CafeFree; )
: > "$LOG"; out=$(printf 'sup3rSecretPw\n' | HOME=$T/home PATH=$M:$PATH bash "$B" wifi-connect 'Cafe:Free')
js 'd["ok"]' <<<"$out" && pass "wifi-connect with password succeeds" || fail "connect: $out"
grep -q 'pwfile mode 600 content 802-11-wireless-security.psk:sup3rSecretPw' "$LOG" && pass "password passed via a private 0600 passwd-file" || fail "pwfile: $(cat "$LOG")"
! grep 'nmcli' "$LOG" | grep -v pwfile | grep -q sup3rSecretPw && pass "password never on the nmcli command line" || fail "password leaked: $(cat "$LOG")"
! grep -q sup3rSecretPw <<<"$out" && pass "password not echoed in the JSON reply" || fail "password in reply"
: > "$LOG"; b wifi-connect HomeNet </dev/null >/dev/null
grep -q 'nmcli connection up uuid 11111111-1111-1111-1111-111111111111' "$LOG" && pass "saved network without password uses the saved profile" || fail "saved connect: $(cat "$LOG")"
out=$(printf 'short\n' | HOME=$T/home PATH=$M:$PATH bash "$B" wifi-connect X; echo rc=$?); grep -q rc=2 <<<"$out" && pass "too-short password refused" || fail "short pw: $out"
rejects "wifi-connect rejects a password argument (must be stdin)" wifi-connect Net pw
rejects "wifi-connect rejects an option-like SSID" wifi-connect --help
rejects "wifi radio rejects bad value" wifi-radio maybe
chk "wifi-disconnect" 'd["ok"]' wifi-disconnect
rejects "wifi-forget requires confirmation" wifi-forget OldNet
: > "$LOG"; chk "wifi-forget with --yes" 'd["ok"]' wifi-forget OldNet --yes
grep -q 'connection delete uuid 22222222-2222-2222-2222-222222222222' "$LOG" && pass "forget deletes by UUID" || fail "forget: $(cat "$LOG")"
chk "wifi-forget unknown network fails cleanly" 'd["ok"] is False' wifi-forget Nope --yes

# ---- bluetooth
chk "bluetooth lists paired + available devices" 'd["available"] and d["powered"] and len(d["devices"]) == 2 and any(x["paired"] for x in d["devices"])' bluetooth
chk "bluetooth-power off" 'd["ok"] and d["powered"] is False' bluetooth-power off
chk "bluetooth reports powered off" 'd["powered"] is False' bluetooth
chk "bluetooth-power on" 'd["powered"] is True' bluetooth-power on
chk "bluetooth-scan" 'd["ok"] and "devices" in d' bluetooth-scan 2
rejects "bluetooth-scan rejects bad seconds" bluetooth-scan '5;id'
rejects "bluetooth-scan rejects > 30 s" bluetooth-scan 60
chk "bluetooth-pair" 'd["ok"]' bluetooth-pair 77:88:99:AA:BB:CC
grep -q 'bluetoothctl trust 77:88:99:AA:BB:CC' "$LOG" && pass "paired device is trusted" || fail "trust: $(cat "$LOG")"
chk "bluetooth-connect" 'd["ok"]' bluetooth-connect 11:22:33:44:55:66
chk "bluetooth-disconnect" 'd["ok"]' bluetooth-disconnect 11:22:33:44:55:66
rejects "bluetooth-remove requires confirmation" bluetooth-remove 11:22:33:44:55:66
chk "bluetooth-remove with --yes" 'd["ok"]' bluetooth-remove 11:22:33:44:55:66 --yes
rejects "bluetooth rejects a bad MAC" bluetooth-connect '11:22:33:44:55'
rejects "bluetooth rejects MAC injection" bluetooth-pair '11:22:33:44:55:66;id'

# ---- audio
chk "audio lists sinks and sources" 'len(d["sinks"]) == 2 and len(d["sources"]) == 1' audio
chk "audio marks the default sink + volume" 'd["sinks"][0]["id"] == 40 and d["sinks"][0]["default"] and d["sinks"][0]["volume"] == 42' audio
chk "audio-volume" 'd["ok"] and d["volume"] == 55' audio-volume sink 40 55
grep -q 'wpctl set-volume 40 55%' "$LOG" && pass "volume passed to wpctl" || fail "vol: $(cat "$LOG")"
chk "audio-mute toggle" 'd["ok"]' audio-mute source 60 toggle
grep -q 'wpctl set-mute 60 toggle' "$LOG" && pass "mute passed to wpctl" || fail "mute: $(cat "$LOG")"
chk "audio-default" 'd["ok"]' audio-default sink 55
rejects "audio-volume rejects > 100" audio-volume sink 40 101
rejects "audio-volume rejects negative" audio-volume sink 40 -5
rejects "audio-volume rejects non-numeric" audio-volume sink 40 loud
rejects "audio rejects a bad kind" audio-volume speaker 40 10
rejects "audio rejects a node name / injection as id" audio-volume sink '@DEFAULT_AUDIO_SINK@' 10
rejects "audio-mute rejects bad state" audio-mute sink 40 maybe

# ---- power
chk "power reports profile, battery, machine, GPU, lid" 'd["profile"] == "balanced" and d["battery"]["percent"] == 77 and d["machine"] == "laptop" and "hybrid" in d["gpu"] and d["lid"]' power
chk "power lists available profiles" 'd["profiles"] == ["performance", "balanced", "power-saver"]' power
chk "power-profile power-saver" 'd["ok"]' power-profile power-saver
grep -q 'graphite-power profile power-saver' "$LOG" && pass "profile change goes through graphite power (milestone 2)" || fail "profile: $(cat "$LOG")"
rejects "power-profile rejects unknown profile" power-profile turbo
rejects "power-profile rejects injection" power-profile 'balanced;id'
rejects "power-profile rejects extra args" power-profile balanced extra

# ---- updates & snapshots
chk "updates reports boot status from the boot check" 'd["update_status"] == "failed" and d["undo_snapshot"] == 3 and d["health"] == "ok"' updates
chk "updates lists snapshots (without #0 current)" 'd["snapshots_available"] and [s["number"] for s in d["snapshots"]] == [4, 3]' updates
chk "update-check lists pending updates" 'd["count"] == 2 and d["updates"][0]["name"] == "linux"' update-check
rejects "rollback requires confirmation" rollback 3
rejects "rollback rejects non-numeric id" rollback abc --yes
rejects "rollback rejects 0" rollback 0 --yes
rejects "rollback rejects negative id" rollback -3 --yes
rejects "rollback rejects injection" rollback '3;id' --yes
rejects "rollback rejects extra args" rollback 3 --yes extra
: > "$LOG"; chk "rollback with --yes uses pkexec" 'd["ok"] and d["reboot_required"]' rollback 3 --yes
grep -q "pkexec $M/graphite-cli rollback 3" "$LOG" && pass "pkexec graphite rollback 3" || fail "pkexec: $(cat "$LOG")"

# ---- absent hardware / daemons -> available:false, valid JSON
E="$T/empty"; mkdir -p "$E"
for c in displays wifi bluetooth audio; do
  out=$(HOME=$T/home PATH=$E:/usr/bin:/bin bash "$B" $c 2>/dev/null)
  js 'd["ok"] and d["available"] is False and d["error"]' <<<"$out" && pass "$c without its tool reports unavailable" || fail "$c absent: $out"
done

# ---- launcher
grep -q 'command -v qs' graphite/bin/graphite-settings && pass "launcher checks for Quickshell" || fail "launcher fallback"
out=$(HOME=$T/home PATH=$E:/usr/bin:/bin bash graphite/bin/graphite-settings open 2>&1); rc=$?
[[ $rc != 0 ]] && grep -q 'Quickshell' <<<"$out" && pass "launcher falls back gracefully without Quickshell" || fail "fallback: rc=$rc $out"
[[ -L graphite/pkgs/graphite-config/PKGBUILD ]] || grep -q 'for f in "$src"/bin/\*' graphite/pkgs/graphite-config/PKGBUILD && pass "PKGBUILD installs every bin/ script (backend included)" || fail "pkgbuild bin"
pkgrel=$(sed -n 's/^pkgrel=//p' graphite/pkgs/graphite-config/PKGBUILD); (( pkgrel >= 39 )) && pass "graphite-config pkgrel >= 39 ($pkgrel)" || fail "pkgrel $pkgrel"

# ---- QML structure
Q=graphite/config/quickshell/graphite-settings/shell.qml
python3 - "$Q" <<'PY' && pass "QML braces/brackets/parens balanced (strings + comments skipped)" || fail "QML unbalanced"
import sys
s = open(sys.argv[1], encoding="utf-8").read()
pairs = {")": "(", "]": "[", "}": "{"}
stack, i, n = [], 0, len(s)
while i < n:
    c = s[i]
    if s.startswith("//", i):
        i = s.find("\n", i); i = n if i < 0 else i; continue
    if s.startswith("/*", i):
        j = s.find("*/", i + 2); i = n if j < 0 else j + 2; continue
    if c in "\"'`":
        q = c; i += 1
        while i < n and s[i] != q:
            i += 2 if s[i] == "\\" else 1
        i += 1; continue
    if c in "([{": stack.append(c)
    elif c in ")]}":
        if not stack or stack.pop() != pairs[c]:
            sys.exit(1)
    i += 1
sys.exit(0 if not stack else 1)
PY
for imp in 'import Quickshell' 'import Quickshell.Io' 'import QtQuick' 'import QtQuick.Layouts'; do
  grep -qx "$imp" "$Q" && pass "QML has $imp" || fail "missing $imp"
done
grep -q 'title: "Graphite Settings"' "$Q" && grep -q 'target: "settings"' "$Q" && pass "window title + IPC target kept (smoke test compatible)" || fail "title/ipc"
for p in displays wifi bluetooth audio power updates about; do
  grep -q "\[\"$p\", " "$Q" && grep -q "root.page === \"$p\"" "$Q" && pass "panel wired: $p" || fail "panel $p missing"
done
for p in appearance store apps; do grep -q "\[\"$p\", " "$Q" && pass "existing page kept: $p" || fail "page $p lost"; done
grep -q 'graphite-settings-backend' "$Q" && pass "QML uses the JSON backend" || fail "backend not used"
grep -q 'stdinEnabled = true' "$Q" && grep -q 'actStdin(\["wifi-connect"' "$Q" && pass "Wi-Fi password sent over stdin" || fail "password stdin"
! grep -qE 'wifi-connect",[^]]*, *pw' "$Q" && pass "Wi-Fi password not passed as an argument" || fail "password argv"
grep -q 'confirmOpen' "$Q" && grep -q '\["rollback", modelData.number, "--yes"\]' "$Q" && pass "rollback asks for confirmation" || fail "rollback confirm"
grep -q '\["wifi-forget"' "$Q" && pass "forget network asks for confirmation" || fail "forget confirm"
! grep -rqE 'pkill -x qs|pgrep -x qs' graphite/config/quickshell/graphite-settings graphite/bin/graphite-settings graphite/bin/graphite-settings-backend && pass "no forbidden pkill/pgrep -x qs" || fail "forbidden qs kill"
grep -q 'secret: true' "$Q" && pass "password field is masked" || fail "masked field"
[[ -f docs/settings.md ]] && grep -q 'graphite-settings-backend' docs/settings.md && pass "docs/settings.md documents the backend" || fail "docs"

echo "settings-ui-check ok=$ok fails=$fails"; exit $((fails>0))
