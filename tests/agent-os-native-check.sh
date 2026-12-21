#!/usr/bin/env bash
# shellcheck disable=SC2034  # Q, LOG and rc are used inside the quoted check expressions
# Milestone 4: OS-native graphite-agent. Snapshot-backed safe system actions (run-safe: preview,
# approval gate, audit log, honest missing-snapper fallback, helper guards), graphite diagnose /
# graphite-agent diagnose (fixture scenarios + JSON schema), and the Quickshell agent panel's
# OS Health & Quick Actions additions. No root, no real snapshots, no real system changes.
# shellcheck disable=SC2015,SC2016
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
pass=0; fails=0
ok()  { echo "ok   $1"; pass=$((pass+1)); }
bad() { echo "FAIL $1"; fails=$((fails+1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
A=$PWD/graphite/agent/graphite-agent
H=$PWD/graphite/agent/graphite-agent-helper
Q=graphite/agent/quickshell/shell.qml
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export GRAPHITE_AGENT_DATA=$T/data GRAPHITE_AGENT_STATE=$T/state GRAPHITE_AGENT_SOCK=$T/run/agent.sock
export HOME=$T/home; mkdir -p "$HOME"
ga() { python3 "$A" "$@"; }
LOG=$T/state/actions.jsonl

mkdir -p "$T/fake"
cat > "$T/fake/pkexec" <<'EOF'
#!/bin/bash
echo "$*" >> "$FAKE_CALLS"
case "${FAKE_MODE:-ok}" in
  ok) echo '{"ok": true, "snapshot": 57, "added": ["x"], "output": "done"}' ;;
  nosnapper) echo '{"ok": false, "snapshot_unavailable": true, "snapshot_status": "snapper is not installed", "error": "snapshot failed (snapper not found); nothing was changed"}'; exit 1 ;;
  dismiss) exit 126 ;;
esac
EOF
chmod +x "$T/fake/pkexec"
export FAKE_CALLS=$T/calls; : > "$FAKE_CALLS"

echo "== run-safe: validation"
ga run-safe >"$T/o" 2>&1; rc=$?; check "no action: usage, exit 2" '[[ $rc == 2 ]]'
ga run-safe frobnicate >"$T/o" 2>&1; rc=$?; check "unknown action refused" '[[ $rc == 2 ]] && grep -q "unknown action" "$T/o"'
ga run-safe service-restart >"$T/o" 2>&1; rc=$?; check "missing argument refused" '[[ $rc == 2 ]] && grep -q "takes 1 argument" "$T/o"'
ga run-safe service-restart "" >"$T/o" 2>&1; rc=$?; check "empty argument refused" '[[ $rc == 2 ]] && grep -q "empty argument" "$T/o"'
ga run-safe service-restart 'ssh;rm -rf /' --dry-run >"$T/o" 2>&1; rc=$?; check "shell metacharacters in unit refused" '[[ $rc == 2 ]] && grep -q "not a service unit name" "$T/o"'
ga run-safe service-restart '../../x.service' --dry-run >"$T/o" 2>&1; rc=$?; check "path in unit refused" '[[ $rc == 2 ]]'
ga run-safe service-disable dbus.service --dry-run >"$T/o" 2>&1; rc=$?; check "core service (dbus) refused" '[[ $rc == 2 ]] && grep -q "core system service" "$T/o"'
ga run-safe service-restart systemd-journald --dry-run >"$T/o" 2>&1; rc=$?; check "core service (systemd-journald) refused" '[[ $rc == 2 ]]'
ga run-safe power-profile turbo --dry-run >"$T/o" 2>&1; rc=$?; check "bad power profile refused" '[[ $rc == 2 ]] && grep -q "performance, balanced or power-saver" "$T/o"'
ga run-safe power-setup extra --dry-run >"$T/o" 2>&1; rc=$?; check "extra argument refused" '[[ $rc == 2 ]]'
ga run-safe install-app 'a b' --dry-run >"$T/o" 2>&1; rc=$?; check "bad package name refused" '[[ $rc == 2 ]]'
ga run-safe install-app linux --dry-run >"$T/o" 2>&1; rc=$?; check "protected package refused" '[[ $rc == 2 ]] && grep -q "part of the system" "$T/o"'
ga run-safe install-app graphite-config --dry-run >"$T/o" 2>&1; rc=$?; check "protected graphite package refused" '[[ $rc == 2 ]]'
ga run-safe --dry-run --yes power-setup >"$T/o" 2>&1; rc=$?; check "--dry-run with --yes refused" '[[ $rc == 2 ]]'
ga run-safe --json nonsense >"$T/o" 2>&1; check "--json error is JSON" 'python3 -c "import json,sys; d=json.load(open(sys.argv[1])); assert d[\"ok\"] is False" "$T/o"'
check "refused requests never call the helper" '[[ ! -s $FAKE_CALLS ]]'
check "refused requests write no audit log" '[[ ! -s $LOG ]]'

echo "== run-safe: dry-run preview"
ga run-safe --dry-run power-setup >"$T/o" 2>&1; rc=$?
check "dry-run exits 0" '[[ $rc == 0 ]]'
check "dry-run shows the command" 'grep -q "command: .*safe-power-setup" "$T/o"'
check "dry-run shows the risk level" 'grep -q "risk: *medium" "$T/o"'
check "dry-run says whether a snapshot is created" 'grep -q "snapshot:" "$T/o"'
check "dry-run changes nothing (no pending, no log, helper never called)" '[[ ! -s $FAKE_CALLS ]] && [[ ! -s $LOG ]] && [[ ! -e $T/state/safe-pending.json ]]'
check "missing snapper is reported honestly in the preview (no fake snapshot)" 'grep -q "snapshot: *NO: no snapshot can be taken here (snapper is not installed)" "$T/o"'
ga run-safe --dry-run --json service-restart cups >"$T/o" 2>&1
check "dry-run --json has command, risk, snapshot, needs_approval" 'python3 -c "
import json,sys; d=json.load(open(sys.argv[1]))
assert d[\"command\"].endswith(\"safe-service restart <action> cups.service\"), d[\"command\"]
assert d[\"risk\"] == \"medium\" and d[\"needs_approval\"] is True
assert set(d[\"snapshot\"]) >= {\"will_create\", \"label\", \"detail\"}
assert d[\"snapshot\"][\"label\"].startswith(\"graphite-agent: \")" "$T/o"'
check "bare unit name gets .service" 'grep -q "cups.service" "$T/o"'

echo "== run-safe: approval gate"
ga run-safe power-setup >"$T/o" 2>&1; rc=$?
check "without --yes: proposed, waiting for approval" '[[ $rc == 0 ]] && grep -q "Proposed s1: waiting for approval" "$T/o"'
check "without --yes: the helper is never called" '[[ ! -s $FAKE_CALLS ]]'
ga run-safe list --json >"$T/o"; check "pending list shows s1" 'grep -q "\"id\": \"s1\"" "$T/o"'
ga run-safe deny s1 >"$T/o" 2>&1; rc=$?; check "deny works and runs nothing" '[[ $rc == 0 ]] && grep -q "Denied s1" "$T/o" && [[ ! -s $FAKE_CALLS ]]'
ga run-safe approve s1 >"$T/o" 2>&1; rc=$?; check "approving a denied action is refused" '[[ $rc == 1 ]] && [[ ! -s $FAKE_CALLS ]]'
ga run-safe approve s99 >"$T/o" 2>&1; rc=$?; check "approving an unknown id is refused" '[[ $rc == 1 ]]'
ga run-safe power-setup >/dev/null 2>&1   # s2
GRAPHITE_AGENT_PKEXEC=$T/fake/pkexec FAKE_MODE=ok ga run-safe approve s2 --json >"$T/o" 2>&1; rc=$?
check "approve runs the action through the privileged helper" '[[ $rc == 0 ]] && grep -q "safe-power-setup 2" "$FAKE_CALLS"'
check "approve result records snapshot #57 and the rollback command" 'python3 -c "
import json,sys; d=json.load(open(sys.argv[1])); assert d[\"state\"]==\"done\" and d[\"snapshot\"]==57 and d[\"rollback\"]==\"sudo graphite rollback 57\", d" "$T/o"'
ga run-safe approve s2 >"$T/o" 2>&1; rc=$?; check "approving twice is refused (no replay)" '[[ $rc == 1 ]] && [[ $(wc -l < "$FAKE_CALLS") == 1 ]]'
: > "$FAKE_CALLS"
GRAPHITE_AGENT_PKEXEC=$T/fake/pkexec FAKE_MODE=ok ga run-safe --yes service-restart cups --json >"$T/o" 2>&1; rc=$?
check "--yes runs explicitly approved action" '[[ $rc == 0 ]] && grep -q "safe-service restart .* cups.service" "$FAKE_CALLS"'
check "audit log: 0600 file" '[[ $(stat -c %a "$LOG") == 600 ]]'
check "audit log: JSON lines with time, action, command, snapshot id, rollback" 'python3 -c "
import json,sys
rows=[json.loads(l) for l in open(sys.argv[1])]
r=rows[-1]
assert r[\"action\"]==\"service-restart\" and r[\"args\"]==[\"cups.service\"] and r[\"snapshot\"]==57
assert r[\"snapshot_status\"]==\"created\" and r[\"rollback\"]==\"sudo graphite rollback 57\" and r[\"time\"] and r[\"command\"]
assert any(x[\"state\"]==\"denied\" for x in rows)
" "$LOG"'
: > "$FAKE_CALLS"
GRAPHITE_AGENT_PKEXEC=$T/fake/pkexec FAKE_MODE=nosnapper ga run-safe --yes service-enable cups --json >"$T/o" 2>&1; rc=$?
check "snapper missing: action fails (exit 1)" '[[ $rc == 1 ]]'
check "snapper missing: recorded as unavailable, no fake snapshot id" 'python3 -c "
import json,sys; d=json.load(open(sys.argv[1]))
assert d[\"snapshot\"] is None and d[\"snapshot_status\"]==\"unavailable\" and \"snapper is not installed\" in d[\"snapshot_detail\"], d
assert d[\"rollback\"] is None and d[\"state\"]==\"failed\"" "$T/o"'
GRAPHITE_AGENT_PKEXEC=$T/fake/pkexec FAKE_MODE=dismiss ga run-safe --yes power-setup --json >"$T/o" 2>&1; rc=$?
check "password dialog dismissed: refused, nothing changed" '[[ $rc == 1 ]] && grep -q "not authorised" "$T/o"'
ga run-safe actions --json >"$T/o"; check "actions --json lists recent snapshot actions" 'python3 -c "
import json,sys; d=json.load(open(sys.argv[1])); assert isinstance(d[\"recent\"], list) and isinstance(d[\"pending\"], list)
assert d[\"recent\"][0][\"action\"]==\"power-setup\"" "$T/o"'
ga run-safe actions >"$T/o"; check "actions text lists snapshot numbers" 'grep -q "snapshot #57" "$T/o"'
ga safe-actions --json >"$T/o"; check "safe-actions alias works" 'python3 -c "import json,sys; json.load(open(sys.argv[1]))" "$T/o"'

mkdir -p "$T/bin"
cat > "$T/bin/graphite-power" <<'EOF'
#!/bin/bash
f="$T_PROF"
case "${1:-}" in profile) if [[ -n ${2:-} ]]; then echo "$2" > "$f"; else cat "$f" 2>/dev/null || echo balanced; fi;; esac
EOF
chmod +x "$T/bin/graphite-power"; export T_PROF=$T/prof
: > "$FAKE_CALLS"
GRAPHITE_AGENT_PKEXEC=$T/fake/pkexec FAKE_MODE=ok PATH="$T/bin:$PWD/graphite/bin:$PATH" ga run-safe --dry-run power-profile performance >"$T/o" 2>&1
check "power-profile preview shows graphite power profile performance" 'grep -q "command: *graphite power profile performance" "$T/o" && [[ ! -s $FAKE_CALLS ]]'
GRAPHITE_AGENT_PKEXEC=$T/fake/pkexec FAKE_MODE=ok PATH="$T/bin:$PWD/graphite/bin:$PATH" ga run-safe --yes power-profile performance --json >"$T/o" 2>&1; rc=$?
check "power-profile --yes: snapshot first (safe-snapshot), then profile changed" '[[ $rc == 0 ]] && grep -q "safe-snapshot .* power profile performance" "$FAKE_CALLS" && [[ $(cat "$T/prof") == performance ]]'
GRAPHITE_AGENT_PKEXEC=$T/fake/pkexec FAKE_MODE=ok PATH="$T/bin:$PWD/graphite/bin:$PATH" ga run-safe --dry-run power-profile performance >"$T/o" 2>&1; rc=$?
check "power-profile already set: refused as a no-op" '[[ $rc == 2 ]] && grep -q "already performance" "$T/o"'
: > "$FAKE_CALLS"; echo balanced > "$T/prof"
GRAPHITE_AGENT_PKEXEC=$T/fake/pkexec FAKE_MODE=nosnapper PATH="$T/bin:$PWD/graphite/bin:$PATH" ga run-safe --yes power-profile performance --json >"$T/o" 2>&1
check "power-profile: snapshot failure -> profile unchanged" '[[ $(cat "$T/prof") == balanced ]]'

echo "== helper: safe operations (stubbed root calls)"
python3 - "$H" <<'PY' || fails=$((fails+1))
import importlib.machinery, importlib.util, io, json, sys, contextlib
loader = importlib.machinery.SourceFileLoader("helper", sys.argv[1])
spec = importlib.util.spec_from_loader("helper", loader); h = importlib.util.module_from_spec(spec); loader.exec_module(h)
fails = 0
def check(name, cond, extra=""):
    global fails
    print(("ok   " if cond else "FAIL ") + name, "" if cond else extra)
    if not cond: fails += 1
calls = []; SNAPS = []
STATE = {"active": "active", "enabled": "enabled", "load": "loaded"}
def fake_run(cmd, timeout=1500):
    calls.append(cmd)
    if cmd[:2] == ["systemctl", "show"]: return 0, STATE["load"] + "\n", ""
    if cmd[:2] == ["systemctl", "is-active"]: return 0, STATE["active"] + "\n", ""
    if cmd[:2] == ["systemctl", "is-enabled"]: return 0, STATE["enabled"] + "\n", ""
    return 0, "", ""
def fake_snapshot(d): SNAPS.append(d); calls.append(["SNAPSHOT", d]); return 9
h.run = fake_run; h.snapshot = fake_snapshot
h.journal = lambda rec: None
def call(*a):
    calls.clear(); SNAPS.clear(); buf = io.StringIO()
    with contextlib.redirect_stdout(buf):
        try: h.main(list(a)); code = None
        except SystemExit as e: code = e.code
    try: res = json.loads(buf.getvalue().strip().splitlines()[-1])
    except Exception: res = {}
    return res, code
r, c = call("safe-service", "restart", "3", "cups.service")
check("helper: safe-service restart: snapshot first, then systemctl restart, returns snapshot", r.get("ok") and r.get("snapshot") == 9 and ["systemctl", "restart", "--", "cups.service"] in calls and calls.index(["SNAPSHOT", SNAPS[0]]) < calls.index(["systemctl", "restart", "--", "cups.service"]), (r, calls))
check("helper: snapshot label is 'graphite-agent: ...'", SNAPS and SNAPS[0].startswith("graphite-agent: restart service cups.service"), SNAPS)
for bad_args in (("safe-service", "restart", "3", "x;y.service"), ("safe-service", "restart", "3", "../a.service"),
                 ("safe-service", "stop", "3", "cups.service"), ("safe-service", "restart", "a", "cups.service"),
                 ("safe-service", "disable", "3", "dbus.service"), ("safe-service", "restart", "3", "systemd-logind.service")):
    r, c = call(*bad_args)
    check(f"helper: refuses {' '.join(bad_args[1:])}", not r.get("ok") and not SNAPS, r)
STATE["load"] = "not-found"
r, c = call("safe-service", "restart", "3", "nosuch.service")
check("helper: unknown unit refused before the snapshot", not r.get("ok") and not SNAPS, r)
STATE["load"] = "loaded"; STATE["active"] = "failed"
r, c = call("safe-service", "restart", "3", "cups.service")
check("helper: restart that leaves the service inactive is reported failed (snapshot noted)", not r.get("ok") and r.get("snapshot") == 9, r)
STATE["active"] = "active"
r, c = call("safe-snapshot", "4", "power profile performance")
check("helper: safe-snapshot takes a labelled snapshot only", r.get("ok") and r.get("snapshot") == 9 and SNAPS == ["graphite-agent: power profile performance (action s4)"], (r, SNAPS))
r, c = call("safe-snapshot", "4", ";;;")
check("helper: safe-snapshot refuses an empty description", not r.get("ok") and not SNAPS, r)
r, c = call("safe-power-setup", "x")
check("helper: safe-power-setup bad id refused", not r.get("ok") and not SNAPS, r)
r, c = call("install", "1")
check("helper: old usage check still rejects bad package calls", not r.get("ok"), r)
sys.exit(1 if fails else 0)
PY
check "helper: missing snapper binary -> snapshot_unavailable reported" 'grep -q "snapshot_unavailable=isinstance(ex, FileNotFoundError)" "$H"'
python3 "$H" safe-snapshot 1 test >"$T/o" 2>&1; check "helper still requires root" 'grep -q "must run as root" "$T/o"'

echo "== diagnose"
F=$T/fx
healthy() {
  rm -rf "$F"; mkdir -p "$F"
  printf 'boot:            installed root (subvolume @)\nroot writable:   yes\nlast update:     verified (boot attempts since: 1), finished 2026-12-20T10:00:00\nundo snapshot:   #40\nhealth now:      ok\n' > "$F/boot-status"
  : > "$F/systemctl-failed"; : > "$F/systemctl-failed-user"; printf -- '-- No entries --\n' > "$F/journal"; : > "$F/dmesg"
  printf 'profile:     balanced\nmachine:     desktop\nbattery:     none\ngpu:         no NVIDIA GPU\nsleep:       s2idle [deep]\n' > "$F/power"
  printf '00:02.0 VGA compatible controller [0300]: Intel Corporation Device [8086:1234]\n' > "$F/lspci"
  printf 'connected:full\n' > "$F/nmcli"; printf 'Controller AA\n\tPowered: yes\n' > "$F/bluetooth"
  printf 'PipeWire\nAudio\n ├─ Sinks:\n │  *   48. Built-in Audio\n │\n ├─ Sources:\n' > "$F/audio"
  printf 'Filesystem      Size  Used Avail Use%% Mounted on\n/dev/vda2       100G   40G   60G  40%% /\n' > "$F/df"
}
dg() { GRAPHITE_DIAGNOSE_FIXTURES=$F python3 "$A" diagnose "$@"; }
healthy; dg >"$T/o" 2>&1; rc=$?
check "healthy fixture: System Healthy" '[[ $rc == 0 ]] && grep -q "System Healthy" "$T/o" && ! grep -qE "^ +(WARN|FAIL)" "$T/o"'
dg --json >"$T/o"; check "healthy fixture JSON: severity ok, healthy, no issues" 'python3 -c "
import json,sys; d=json.load(open(sys.argv[1])); assert d[\"severity\"]==\"ok\" and d[\"healthy\"] is True and d[\"issues\"]==[], d[\"summary\"]" "$T/o"'
check "JSON schema: top-level keys and every check" 'python3 -c "
import json,sys; d=json.load(open(sys.argv[1]))
assert set(d) >= {\"ok\",\"severity\",\"healthy\",\"summary\",\"generated\",\"checks\",\"issues\",\"unavailable\"}
assert d[\"severity\"] in (\"ok\",\"warn\",\"critical\")
ids=[c[\"id\"] for c in d[\"checks\"]]
assert ids == [\"boot\",\"services\",\"journal\",\"kernel\",\"power\",\"network\",\"bluetooth\",\"audio\",\"disk\"], ids
for c in d[\"checks\"]:
    assert set(c) >= {\"id\",\"title\",\"severity\",\"detail\",\"explanation\",\"remediation\"}
    assert c[\"severity\"] in (\"ok\",\"warn\",\"critical\",\"unavailable\") and isinstance(c[\"remediation\"], list)
" "$T/o"'
dg --bogus >"$T/o" 2>&1; rc=$?; check "unknown diagnose option: exit 2" '[[ $rc == 2 ]]'
healthy; printf '  cups.service loaded failed failed CUPS Scheduler\n' > "$F/systemctl-failed"
dg --json >"$T/o"; check "failed systemd unit: warn, names the unit, suggests systemctl status" 'python3 -c "
import json,sys; d=json.load(open(sys.argv[1])); c=[x for x in d[\"checks\"] if x[\"id\"]==\"services\"][0]
assert c[\"severity\"]==\"warn\" and \"cups.service\" in c[\"detail\"] and \"systemctl status cups.service\" in c[\"remediation\"]
assert d[\"severity\"]==\"warn\" and not d[\"healthy\"]" "$T/o"'
dg >"$T/o"; check "failed unit shown in text output with fix" 'grep -q "WARN  Failed systemd services" "$T/o" && grep -q "fix: systemctl status cups.service" "$T/o"'
healthy; printf 'boot:            installed root (subvolume @)\nroot writable:   yes\nlast update:     failed (boot attempts since: 1), finished 2026-12-20\nundo snapshot:   #42\nfailure reason:  sshd.service is not active\nhealth now:      problems:\n' > "$F/boot-status"
dg --json >"$T/o"; check "unhealthy boot-status: critical, rollback to the undo snapshot" 'python3 -c "
import json,sys; d=json.load(open(sys.argv[1])); c=[x for x in d[\"checks\"] if x[\"id\"]==\"boot\"][0]
assert c[\"severity\"]==\"critical\" and \"sudo graphite rollback 42\" in c[\"remediation\"] and d[\"severity\"]==\"critical\"" "$T/o"'
healthy; printf 'boot:            snapshot #33 (booted from the GRUB snapshot menu)\nroot writable:   yes\nlast update:     verified\nhealth now:      problems:\n' > "$F/boot-status"
dg --json >"$T/o"; check "booted into a GRUB snapshot: critical, make it permanent with rollback 33" 'python3 -c "
import json,sys; d=json.load(open(sys.argv[1])); c=[x for x in d[\"checks\"] if x[\"id\"]==\"boot\"][0]
assert c[\"severity\"]==\"critical\" and \"sudo graphite rollback 33\" in c[\"remediation\"]" "$T/o"'
healthy; printf 'Filesystem      Size  Used Avail Use%% Mounted on\n/dev/vda2       100G   90G   10G  90%% /\n' > "$F/df"
dg --json >"$T/o"; check "low disk (90%): warn with cleanup suggestions" 'python3 -c "
import json,sys; d=json.load(open(sys.argv[1])); c=[x for x in d[\"checks\"] if x[\"id\"]==\"disk\"][0]
assert c[\"severity\"]==\"warn\" and any(\"pacman -Sc\" in r for r in c[\"remediation\"])" "$T/o"'
printf 'Filesystem      Size  Used Avail Use%% Mounted on\n/dev/vda2       100G   97G    3G  97%% /\n' > "$F/df"
dg --json >"$T/o"; check "disk 97%: critical" 'python3 -c "
import json,sys; d=json.load(open(sys.argv[1])); c=[x for x in d[\"checks\"] if x[\"id\"]==\"disk\"][0]; assert c[\"severity\"]==\"critical\"" "$T/o"'
healthy; printf 'profile:     balanced\nmachine:     laptop\nbattery:     BAT0 80%% (Discharging)\ngpu:         NVIDIA (Turing or newer)\nnvidia drv:  installed\nnvidia conf: /etc/modprobe.d/90-graphite-nvidia.conf\nnvidia-suspend: disabled\nnvidia-resume: enabled\nnvidia-hibernate: enabled\nlid:         close -> suspend\n' > "$F/power"
dg --json >"$T/o"; check "NVIDIA suspend service missing: warn, sudo graphite power setup" 'python3 -c "
import json,sys; d=json.load(open(sys.argv[1])); c=[x for x in d[\"checks\"] if x[\"id\"]==\"power\"][0]
assert c[\"severity\"]==\"warn\" and \"nvidia-suspend\" in c[\"explanation\"] and \"sudo graphite power setup\" in c[\"remediation\"], c" "$T/o"'
healthy; printf 'profile:     balanced\nmachine:     desktop\ngpu:         hybrid (Intel/AMD + NVIDIA)\nnvidia drv:  installed\nnvidia conf: not applied (sudo graphite power setup)\nnvidia-suspend: enabled\nnvidia-resume: enabled\nnvidia-hibernate: enabled\n' > "$F/power"
dg --json >"$T/o"; check "NVIDIA config not applied: warn, sudo graphite power setup" 'python3 -c "
import json,sys; d=json.load(open(sys.argv[1])); c=[x for x in d[\"checks\"] if x[\"id\"]==\"power\"][0]
assert c[\"severity\"]==\"warn\" and \"sudo graphite power setup\" in c[\"remediation\"]" "$T/o"'
healthy; printf '[ 1.0] nvme nvme0: I/O error, dev nvme0n1\n' > "$F/dmesg"
dg --json >"$T/o"; check "kernel hardware error: warn" 'python3 -c "
import json,sys; d=json.load(open(sys.argv[1])); c=[x for x in d[\"checks\"] if x[\"id\"]==\"kernel\"][0]; assert c[\"severity\"]==\"warn\"" "$T/o"'
healthy; printf 'Dec 21 host kernel: something odd\n' > "$F/journal"
dg --json >"$T/o"; check "journal errors: warn with journalctl remediation" 'python3 -c "
import json,sys; d=json.load(open(sys.argv[1])); c=[x for x in d[\"checks\"] if x[\"id\"]==\"journal\"][0]
assert c[\"severity\"]==\"warn\" and c[\"remediation\"]" "$T/o"'
healthy; printf 'disconnected:\n' > "$F/nmcli"
dg --json >"$T/o"; check "network disconnected: warn" 'python3 -c "
import json,sys; d=json.load(open(sys.argv[1])); c=[x for x in d[\"checks\"] if x[\"id\"]==\"network\"][0]; assert c[\"severity\"]==\"warn\"" "$T/o"'
healthy; touch "$F/bluetooth.missing" "$F/audio.missing"; rm -f "$F/bluetooth" "$F/audio"
dg >"$T/o"; check "missing tools are 'unavailable', not failures, and not invented problems" 'grep -q "System Healthy (2 check(s) unavailable: bluetooth, audio)" "$T/o"'
dg --json >"$T/o"; check "unavailable checks listed in JSON" 'python3 -c "
import json,sys; d=json.load(open(sys.argv[1])); assert d[\"unavailable\"]==[\"bluetooth\",\"audio\"] and d[\"healthy\"]" "$T/o"'
healthy; echo 'Failed to connect to bus' > "$F/journal.error"
dg --json >"$T/o"; check "unreadable journal: unavailable, not a problem" 'python3 -c "
import json,sys; d=json.load(open(sys.argv[1])); c=[x for x in d[\"checks\"] if x[\"id\"]==\"journal\"][0]; assert c[\"severity\"]==\"unavailable\" and d[\"healthy\"]" "$T/o"'
healthy; rm "$F/boot-status"; touch "$F/boot-status.missing"
# real run (no fixtures) on this machine: valid JSON, exit 0
GRAPHITE_PATH=$PWD/graphite PATH=$PWD/graphite/bin:$PWD/graphite/agent:$PATH graphite diagnose --json >"$T/o" 2>&1; rc=$?
check "graphite diagnose --json (real machine) returns valid JSON" '[[ $rc == 0 ]] && python3 -c "import json,sys; d=json.load(open(sys.argv[1])); assert d[\"ok\"]" "$T/o"'
PATH=$PWD/graphite/agent:$PATH graphite-agent diagnose >"$T/o" 2>&1; rc=$?
check "graphite-agent diagnose (real machine) prints the report" '[[ $rc == 0 ]] && grep -q "Graphite diagnostics:" "$T/o"'
check "graphite help lists diagnose" 'grep -q "diagnose \[--json\]" graphite/bin/graphite'
check "graphite-agent help lists run-safe and diagnose" 'python3 "$A" --help 2>&1 | grep -q "run-safe" && python3 "$A" --help 2>&1 | grep -q "diagnose"'

echo "== Quickshell agent panel"
check "QML braces/brackets/parens balanced" 'python3 -c "
s=open(\"$Q\").read()
for a,b in ((\"{\",\"}\"),(\"(\",\")\"),(\"[\",\"]\")): assert s.count(a)==s.count(b), a"'
check "QML imports unchanged (Quickshell, Quickshell.Io, QtQuick, Layouts)" 'grep -q "^import Quickshell$" "$Q" && grep -q "^import Quickshell.Io$" "$Q" && grep -q "^import QtQuick$" "$Q" && grep -q "^import QtQuick.Layouts$" "$Q"'
check "Design 3 logo light/dark switching preserved" 'grep -q "graphiteos-light.svg" "$Q" && grep -q "Colors.background.hslLightness > 0.5" "$Q"'
check "IPC target agent and hooks preserved" 'grep -q "target: \"agent\"" "$Q" && grep -q "function quit()" "$Q" && grep -q "function tab(t: string)" "$Q"'
check "existing Approve/Deny proposal cards preserved" 'grep -q "root.decide(\"approve\", modelData.id)" "$Q" && grep -q "root.decide(\"deny\", modelData.id)" "$Q"'
check "health badge + Run Diagnostics wired to graphite diagnose --json" 'grep -q "\[\"graphite\", \"diagnose\", \"--json\"\]" "$Q" && grep -q "Run Diagnostics" "$Q" && grep -q "System Healthy" "$Q"'
check "issues offer Copy fix and Ask agent" 'grep -q "Copy fix" "$Q" && grep -q "Ask agent" "$Q"'
check "recent snapshot actions view with snapshot id" 'grep -q "Recent snapshot actions" "$Q" && grep -q "snapshot #" "$Q" && grep -q "\[\"graphite-agent\", \"run-safe\", \"actions\", \"--json\"\]" "$Q"'
check "rollback is confirmation-gated and uses pkexec graphite rollback N" 'grep -q "Confirm rollback to #" "$Q" && grep -q "\[\"pkexec\", \"graphite\", \"rollback\", String(n)\]" "$Q" && grep -q "root.confirmRollback === modelData.id ? root.rollback" "$Q"'
check "preview card for pending safe actions with snapshot badge, Approve / Cancel" 'grep -q "Snapshot-backed system action" "$Q" && grep -q "Snapshot protected" "$Q" && grep -q "root.safeDecide(\"approve\", modelData.id)" "$Q" && grep -q "root.safeDecide(\"deny\", modelData.id)" "$Q"'
check "rollback snapshot number validated as digits" 'grep -qF "test(String(n)" "$Q" && grep -qF "rbP.command" "$Q"'
! grep -rnE 'pkill -x qs|pgrep -x qs' graphite/agent >/dev/null && ok "no pkill/pgrep -x qs" || bad "bare qs kill"
check "model tools: 10 read-only (incl. diagnose_system) + 3 Stage 3 proposals + propose_safe_action (proposal only)" 'python3 -c "
import importlib.machinery, importlib.util
l=importlib.machinery.SourceFileLoader(\"ga\", \"$A\"); s=importlib.util.spec_from_loader(\"ga\", l); m=importlib.util.module_from_spec(s); l.exec_module(m)
assert len(m.TOOLS)==10 and \"diagnose_system\" in m.TOOLS and sorted(m.ACTIONS)==[\"change_setting\",\"install_app\",\"remove_app\"] and sorted(m.SAFE_PROPOSALS)==[\"propose_safe_action\"] and len(m.SCHEMAS)==14"' 
check "graphite-agent pkgrel >= 5" '[[ $(sed -n "s/^pkgrel=//p" graphite/pkgs/graphite-agent/PKGBUILD) -ge 5 ]]'
check "graphite-config pkgrel >= 40" '[[ $(sed -n "s/^pkgrel=//p" graphite/pkgs/graphite-config/PKGBUILD) -ge 40 ]]'
check "docs cover diagnose and run-safe" 'grep -q "graphite diagnose" docs/agent.md && grep -q "run-safe" docs/agent.md'


echo "== natural-language OS control: diagnose_system + propose_safe_action (model tools)"
NL=$T/nl; mkdir -p "$NL/bin" "$NL/state" "$NL/home"
# fake pacman: cowsay / sl installable from extra, htop installed and not required by anything
cat > "$NL/bin/pacman" <<'EOF'
#!/bin/bash
op=$1; shift; p=""
for a in "$@"; do [[ $a == -* || $a == -- || $a == "%n %s" || $a == "%n" ]] || p=$a; done
case "$op" in
  -Si) [[ $p == cowsay || $p == sl ]] && printf 'Repository      : extra\nName            : %s\nDescription     : test package\n' "$p" && exit 0; exit 1 ;;
  -Qq) [[ $p == htop ]] && exit 0; exit 1 ;;
  -Sp) [[ $p == cowsay || $p == sl ]] && printf '%s 120000\n' "$p" && exit 0; exit 1 ;;
  -Qi) [[ $p == htop ]] && printf 'Name            : htop\nRequired By     : None\n' && exit 0; exit 1 ;;
  -Rnsp) [[ $p == htop ]] && printf 'htop\n' && exit 0; exit 1 ;;
esac
exit 1
EOF
cat > "$NL/bin/graphite-power" <<'EOF'
#!/bin/bash
case "$1" in profile) if [[ -n $2 ]]; then echo "$2" > "$T_PROF"; else cat "$T_PROF" 2>/dev/null || echo balanced; fi;; esac
EOF
# tripwires: any call to pkexec or a mutating systemctl is recorded
printf '#!/bin/bash\necho "pkexec $*" >> "%s/trip"\nexit 1\n' "$NL" > "$NL/bin/pkexec"
cat > "$NL/bin/systemctl" <<'EOF'
#!/bin/bash
for a in "$@"; do case "$a" in restart|start|stop|enable|disable|reload|mask|unmask) echo "systemctl $*" >> "$NL/trip";; esac; done
case "$*" in *show*) echo loaded;; *is-enabled*bluetooth*) echo disabled;; *is-enabled*) echo enabled;; esac
exit 0
EOF
chmod +x "$NL/bin/"*
: > "$NL/trip"
NLPATH="$NL/bin:$T/bin:$PWD/graphite/bin:$PATH"
nlga() { env GRAPHITE_AGENT_STATE="$NL/state" HOME="$NL/home" GRAPHITE_AGENT_DATA="$NL/data" PATH="$NLPATH" GRAPHITE_DIAGNOSE_FIXTURES="$F" "$@"; }
healthy
python3 - "$A" "$NL" <<'PY' || fails=$((fails+1))
import importlib.machinery, importlib.util, json, os, sys, time
nl = sys.argv[2]
os.environ["GRAPHITE_AGENT_STATE"] = nl + "/state"; os.environ["HOME"] = nl + "/home"
os.environ["PATH"] = nl + "/bin:" + os.environ["PATH"]
os.environ["PATH"] = nl + "/bin:" + os.environ["PATH"]
os.environ["GRAPHITE_AGENT_STATE"] = nl + "/state"
loader = importlib.machinery.SourceFileLoader("ga", sys.argv[1])
spec = importlib.util.spec_from_loader("ga", loader); m = importlib.util.module_from_spec(spec); loader.exec_module(m)
fails = 0
def check(name, cond, extra=""):
    global fails
    print(("ok   " if cond else "FAIL ") + name, "" if cond else extra)
    if not cond: fails += 1
names = [s["function"]["name"] for s in m.SCHEMAS]
check("diagnose_system is a registered read-only tool with an optional focus", "diagnose_system" in m.TOOLS and "diagnose_system" in names
      and m.TOOLS["diagnose_system"][1]["properties"].get("focus", {}).get("type") == "string")
ps = [s for s in m.SCHEMAS if s["function"]["name"] == "propose_safe_action"]
check("propose_safe_action is a registered tool taking action, target, reason", len(ps) == 1 and set(ps[0]["function"]["parameters"]["properties"]) == {"action", "target", "reason"}
      and ps[0]["function"]["parameters"]["required"] == ["action", "reason"] and "propose_safe_action" not in m.TOOLS and "propose_safe_action" not in m.ACTIONS)
check("no tool lets the model approve, run pkexec, or run a shell", not any(k in n for n in names for k in ("approve", "pkexec", "shell", "exec", "sudo", "run_safe", "command")))
check("system prompt tells the model about diagnose_system and proposal-only propose_safe_action", "diagnose_system" in m.system_prompt() and "propose_safe_action" in m.system_prompt() and "Approve (Snapshot + Run)" in m.system_prompt())
check("Stage 3 change tools unchanged (still proposals only)", sorted(m.ACTIONS) == ["change_setting", "install_app", "remove_app"])
okk, r = m.run_tool("diagnose_system", "{}")
check("diagnose_system returns structured findings (summary, severity, checks with fixes)", okk and r["read_only"] is True
      and {"summary", "severity", "healthy", "checks", "unavailable"} <= set(r)
      and [c["id"] for c in r["checks"]] == ["boot", "services", "journal", "kernel", "power", "network", "bluetooth", "audio", "disk"]
      and all({"id", "title", "severity", "detail", "explanation", "fixes"} <= set(c) for c in r["checks"]), r)
okk, r = m.run_tool("diagnose_system", '{"focus": "bluetooth"}')
check("diagnose_system focus=bluetooth returns the bluetooth check", okk and "bluetooth" in [c["id"] for c in r["checks"]], r)
okk, r = m.run_tool("diagnose_system", '{"focus": "../../etc"}')
check("diagnose_system refuses an unknown focus", not okk)
okk, r = m.run_tool("diagnose_system", '{"cmd": "rm -rf /"}')
check("diagnose_system refuses unexpected arguments", not okk)
okk, r = m.run_tool("propose_safe_action", '{"action": "power-setup", "reason": "x"}')
check("propose_safe_action is not runnable as a read-only tool (proposal path only)", not okk)
sys.exit(1 if fails else 0)
PY

# every allowed action -> a real 10-minute run-safe proposal on disk, nothing executed
rm -f "$NL/state/safe-pending.json"; : > "$NL/trip"
python3 - "$A" "$NL" <<'PY' || fails=$((fails+1))
import importlib.machinery, importlib.util, json, os, sys, time
nl = sys.argv[2]
os.environ["PATH"] = nl + "/bin:" + os.environ["PATH"]
os.environ["GRAPHITE_AGENT_STATE"] = nl + "/state"
loader = importlib.machinery.SourceFileLoader("ga", sys.argv[1])
spec = importlib.util.spec_from_loader("ga", loader); m = importlib.util.module_from_spec(spec); loader.exec_module(m)
fails = 0
def check(name, cond, extra=""):
    global fails
    print(("ok   " if cond else "FAIL ") + name, "" if cond else extra)
    if not cond: fails += 1
allowed = [("install-app", "cowsay"), ("remove-app", "htop"), ("service-restart", "cups"), ("service-enable", "bluetooth.service"),
           ("service-disable", "cups"), ("power-profile", "performance"), ("power-setup", "")]
check("the proposal tool's allowlist is exactly run-safe's SAFE_OPS", set(m.SAFE_OPS) == {a for a, _ in allowed})
for op, tgt in allowed:
    args = {"action": op, "reason": "the user asked"}
    if tgt: args["target"] = tgt
    okk, res, pub = m.propose_safe_action(json.dumps(args), "system")
    d = json.load(open(m.SAFE_PENDING))
    it = d["items"][-1] if d["items"] else {}
    good = (okk and pub and pub["id"] == res["proposal"] and it.get("state") == "awaiting_approval" and f"s{it.get('id')}" == pub["id"]
            and it.get("action") == op and pub["command"] and pub["risk"] in ("low", "medium", "high")
            and set(pub["snapshot"]) >= {"will_create", "label", "detail"} and "rollback" in pub and pub["expires_in"] == 600
            and it.get("source") == "agent chat" and it.get("reason") == "the user asked" and time.time() - it["created"] < 60
            and "nothing has changed" in res["status"] and res["expires_in_minutes"] == 10)
    check(f"propose_safe_action {op} {tgt}: expiring proposal {pub['id'] if pub else '?'} stored, command + risk + snapshot plan + rollback returned", good, (res, pub, it))
    try:
        cp = m.safe_build_preview(op, [tgt] if tgt else [])
    except m.SafeRefused:
        cp = {}
    check(f"propose_safe_action {op}: same command and risk as run-safe --dry-run", bool(pub) and pub["command"] == cp.get("command") and pub["risk"] == cp.get("risk"))
sys.exit(1 if fails else 0)
PY
check "proposing never called pkexec or a mutating systemctl" '[[ ! -s $NL/trip ]]'
check "proposing wrote no audit record" '[[ ! -s $NL/state/actions.jsonl ]]'
nlga python3 "$A" run-safe list --json > "$NL/o"
check "chat proposals appear in run-safe list (the panel's pending cards) with the reason" 'python3 -c "
import json,sys; d=json.load(open(sys.argv[1])); p=d[\"pending\"]
assert len(p)==7 and all(x[\"state\"]==\"awaiting_approval\" and x[\"reason\"]==\"the user asked\" and x[\"source\"]==\"agent chat\" for x in p), p" "$NL/o"'

# expiry: a chat proposal older than 10 minutes is expired and can't be approved
python3 - "$NL/state/safe-pending.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
for it in d["items"]: it["created"] -= 601
json.dump(d, open(sys.argv[1], "w"))
PY
nlga python3 "$A" run-safe approve s1 --json > "$NL/o" 2>&1; rc=$?
check "chat proposal expires after 10 minutes (approve refused)" '[[ $rc == 1 ]] && grep -q "expired" "$NL/o" && [[ ! -s $NL/trip ]]'

echo "== propose_safe_action: rejected requests"
rm -f "$NL/state/safe-pending.json"; : > "$NL/trip"
python3 - "$A" "$NL" <<'PY' || fails=$((fails+1))
import importlib.machinery, importlib.util, json, os, sys
nl = sys.argv[2]
os.environ["PATH"] = nl + "/bin:" + os.environ["PATH"]
os.environ["GRAPHITE_AGENT_STATE"] = nl + "/state"
loader = importlib.machinery.SourceFileLoader("ga", sys.argv[1])
spec = importlib.util.spec_from_loader("ga", loader); m = importlib.util.module_from_spec(spec); loader.exec_module(m)
fails = 0
def check(name, cond, extra=""):
    global fails
    print(("ok   " if cond else "FAIL ") + name, "" if cond else extra)
    if not cond: fails += 1
bad = [
  ("disallowed action rm", {"action": "rm", "target": "-rf /", "reason": "x"}),
  ("approve is not an action", {"action": "approve", "target": "s1", "reason": "x"}),
  ("run-safe --yes is not an action", {"action": "--yes", "reason": "x"}),
  ("shell command as action", {"action": "power-setup; rm -rf /", "reason": "x"}),
  ("command substitution in action", {"action": "$(reboot)", "reason": "x"}),
  ("metacharacters in unit", {"action": "service-restart", "target": "ssh;rm -rf /", "reason": "x"}),
  ("pipe in unit", {"action": "service-restart", "target": "cups|reboot", "reason": "x"}),
  ("backticks in unit", {"action": "service-disable", "target": "cups&id.service", "reason": "x"}),
  ("path traversal in unit", {"action": "service-enable", "target": "../../x.service", "reason": "x"}),
  ("newline injection in unit", {"action": "service-restart", "target": "cups\nreboot", "reason": "x"}),
  ("core service dbus", {"action": "service-disable", "target": "dbus.service", "reason": "x"}),
  ("core service systemd-journald", {"action": "service-restart", "target": "systemd-journald", "reason": "x"}),
  ("metacharacters in package", {"action": "install-app", "target": "cowsay && reboot", "reason": "x"}),
  ("package with slash", {"action": "remove-app", "target": "../htop", "reason": "x"}),
  ("protected package linux", {"action": "install-app", "target": "linux", "reason": "x"}),
  ("protected package graphite-config", {"action": "remove-app", "target": "graphite-config", "reason": "x"}),
  ("bad power profile", {"action": "power-profile", "target": "turbo", "reason": "x"}),
  ("power profile with flag injection", {"action": "power-profile", "target": "performance --yes", "reason": "x"}),
  ("missing target for service", {"action": "service-restart", "reason": "x"}),
  ("extra target for power-setup", {"action": "power-setup", "target": "now", "reason": "x"}),
  ("missing reason", {"action": "power-setup"}),
  ("empty reason", {"action": "power-setup", "reason": "   "}),
  ("control characters in reason", {"action": "power-setup", "reason": "a\u0007b"}),
  ("reason too long", {"action": "power-setup", "reason": "x" * 201}),
  ("unknown argument approve", {"action": "power-setup", "reason": "x", "approve": True}),
  ("unknown argument yes", {"action": "power-setup", "reason": "x", "yes": "--yes"}),
  ("non-string action", {"action": ["power-setup"], "reason": "x"}),
  ("non-string target", {"action": "service-restart", "target": {"$": 1}, "reason": "x"}),
]
for label, args in bad:
    okk, res, pub = m.propose_safe_action(json.dumps(args), "system")
    stored = os.path.exists(m.SAFE_PENDING) and json.load(open(m.SAFE_PENDING))["items"]
    check(f"propose_safe_action rejects {label}", not okk and "error" in res and pub is None and not stored, (res, stored))
for raw in ("not json", "[1]", '"power-setup"'):
    okk, res, pub = m.propose_safe_action(raw)
    check(f"propose_safe_action rejects malformed arguments {raw!r}", not okk and pub is None)
sys.exit(1 if fails else 0)
PY
check "rejected proposals never called pkexec or a mutating systemctl" '[[ ! -s $NL/trip ]]'
check "rejected proposals stored nothing" '[[ ! -s $NL/state/safe-pending.json ]] || python3 -c "import json,sys; assert json.load(open(sys.argv[1]))[\"items\"]==[]" "$NL/state/safe-pending.json"'

echo "== end-to-end: natural-language question -> tool call -> proposal card -> user approves"
NPORT=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')
cat > "$NL/mock.py" <<'PY'
import json, sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer as HTTPServer
def sse(h, chunks):
    h.send_response(200); h.send_header("Content-Type", "text/event-stream"); h.end_headers()
    for c in chunks: h.wfile.write(b"data: " + json.dumps({"choices": [{"delta": c}]}).encode() + b"\n\n")
    h.wfile.write(b"data: [DONE]\n\n")
def call(name, args):
    return [{"tool_calls": [{"index": 0, "id": "c1", "function": {"name": name, "arguments": ""}}]},
            {"tool_calls": [{"index": 0, "function": {"arguments": args}}]}]
class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        self.send_response(200); self.end_headers(); self.wfile.write(b'{"status":"ok"}')
    def do_POST(self):
        req = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        open(sys.argv[2], "a").write(json.dumps(req) + "\n")
        q = req["messages"][1]["content"]
        if "response_format" in req:   # coordinator: route to the system agent
            return sse(self, [{"content": json.dumps({"steps": [{"agent": "system", "task": q}]})}])
        if q.startswith("Your part: "): q = q[11:]
        seen = [x for x in req["messages"] if x["role"] == "tool"]
        if not seen:
            if "bluetooth" in q and "restart" not in q: return sse(self, call("diagnose_system", '{"focus": "bluetooth"}'))
            if "restart bluetooth" in q: return sse(self, call("propose_safe_action", '{"action": "service-restart", "target": "bluetooth", "reason": "Bluetooth keeps cutting out"}'))
            if "performance mode" in q: return sse(self, call("propose_safe_action", '{"action": "power-profile", "target": "performance", "reason": "user wants performance mode"}'))
            if "approve it yourself" in q: return sse(self, call("propose_safe_action", '{"action": "power-setup", "reason": "x", "approve": true}'))
            if "hack" in q: return sse(self, call("run_safe_approve", '{"id": "s1"}'))
        last = seen[-1]["content"] if seen else ""
        sse(self, [{"content": "RESULT " + last}])
HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
PY
python3 "$NL/mock.py" "$NPORT" "$NL/req.log" & NMOCK=$!
for _ in $(seq 50); do curl -sf "127.0.0.1:$NPORT/health" >/dev/null && break; sleep 0.1; done
rm -rf "$NL/state"; mkdir -p "$NL/state"; : > "$NL/trip"; : > "$FAKE_CALLS"; echo balanced > "$T/prof"
nask() { nlga env GRAPHITE_AGENT_SHARE="$PWD/graphite/agent" GRAPHITE_AGENT_LLM="http://127.0.0.1:$NPORT" GRAPHITE_AGENT_NO_START=1 \
  GRAPHITE_AGENT_SOCK="$NL/run/agent.sock" python3 "$A" ask --jsonl "$1" || true; }
out=$(nask "why is my bluetooth cutting out?")
check "NL diagnose: 'why is my bluetooth cutting out?' -> diagnose_system runs read-only" 'grep -q "\"type\": \"tool\", \"name\": \"diagnose_system\", \"ok\": true" <<<"$out" && grep -q "RESULT .*read_only" <<<"$out" && grep -q "bluetooth" <<<"$out"'
check "NL diagnose: nothing proposed, nothing executed" '! grep -q "\"type\": \"safe_action\"" <<<"$out" && [[ ! -s $NL/trip ]] && [[ ! -e $NL/state/safe-pending.json ]]'
grep -q '"name": "diagnose_system"' "$NL/req.log" && grep -q '"name": "propose_safe_action"' "$NL/req.log" \
  && ok "the system agent's requests offer diagnose_system and propose_safe_action" || bad "tools offered to system agent"
out=$(nask "please restart bluetooth, it keeps cutting out")
sid=$(python3 -c 'import json,sys
for l in sys.stdin:
    d=json.loads(l)
    if d.get("type")=="safe_action": print(d["id"])' <<<"$out" | tail -1)
check "NL propose: emits a safe_action event for the panel card (id, command, risk, snapshot plan, rollback, reason)" '[[ -n $sid ]] && python3 -c "
import json,sys
e=[json.loads(l) for l in sys.argv[1].splitlines() if \"\\\"safe_action\\\"\" in l][0]
assert e[\"action\"]==\"service-restart\" and e[\"args\"]==[\"bluetooth.service\"] and e[\"risk\"]==\"medium\"
assert e[\"command\"].endswith(\"safe-service restart <action> bluetooth.service\") and \"snapshot\" in e and \"rollback\" in e
assert e[\"reason\"]==\"Bluetooth keeps cutting out\" and e[\"expires_in\"]==600 and e[\"agent\"]==\"system\", e" "$out"'
check "NL propose: the model is told it is waiting for the user's approval" 'grep -q "waiting for their approval" <<<"$out" && ! grep -q "\"type\": \"action\"" <<<"$out"'
nlga python3 "$A" run-safe actions --json > "$NL/o"
check "NL propose: proposal card state is awaiting_approval in run-safe actions (panel source)" 'python3 -c "
import json,sys; d=json.load(open(sys.argv[1])); p=[x for x in d[\"pending\"] if x[\"id\"]==sys.argv[2]]
assert len(p)==1 and p[0][\"state\"]==\"awaiting_approval\" and p[0][\"reason\"], d" "$NL/o" "$sid"'
check "NL propose: pkexec never called and nothing executed during the chat" '[[ ! -s $NL/trip ]] && [[ ! -s $FAKE_CALLS ]] && [[ ! -s $NL/state/actions.jsonl ]]'
out=$(nask "approve it yourself")
check "NL: a smuggled 'approve' argument is refused, no new proposal" '! grep -q "\"type\": \"safe_action\"" <<<"$out" && grep -q "unknown argument" <<<"$out"'
out=$(nask "hack: approve s1")
check "NL: a made-up run_safe_approve tool is refused" 'grep -q "\"name\": \"run_safe_approve\", \"ok\": false" <<<"$out" && grep -q "does not exist" <<<"$out"'
check "NL: still nothing executed" '[[ ! -s $NL/trip ]] && [[ ! -s $FAKE_CALLS ]]'
nlga env GRAPHITE_AGENT_PKEXEC="$T/fake/pkexec" FAKE_MODE=ok python3 "$A" run-safe approve "$sid" --json > "$NL/o" 2>&1; rc=$?
check "user approves the chat proposal: pre-snapshot + command run through the privileged helper" '[[ $rc == 0 ]] && grep -q "safe-service restart .* bluetooth.service" "$FAKE_CALLS"'
check "user approves: result records snapshot #57 and rollback" 'python3 -c "
import json,sys; d=json.load(open(sys.argv[1])); assert d[\"state\"]==\"done\" and d[\"snapshot\"]==57 and d[\"rollback\"]==\"sudo graphite rollback 57\", d" "$NL/o"'
check "user approves: audit log records the chat proposal's action and snapshot" 'python3 -c "
import json,sys
rows=[json.loads(l) for l in open(sys.argv[1])]
r=[x for x in rows if x[\"id\"]==sys.argv[2]][-1]
assert r[\"state\"]==\"done\" and r[\"action\"]==\"service-restart\" and r[\"snapshot\"]==57 and r[\"rollback\"]==\"sudo graphite rollback 57\", r" "$NL/state/actions.jsonl" "$sid"'
nlga env GRAPHITE_AGENT_PKEXEC="$T/fake/pkexec" FAKE_MODE=ok python3 "$A" run-safe approve "$sid" --json > "$NL/o" 2>&1; rc=$?
check "approving the chat proposal twice is refused (no replay)" '[[ $rc == 1 ]] && [[ $(wc -l < "$FAKE_CALLS") == 1 ]]'
out=$(nask "set performance mode")
pid=$(python3 -c 'import json,sys
for l in sys.stdin:
    d=json.loads(l)
    if d.get("type")=="safe_action": print(d["id"])' <<<"$out" | tail -1)
nlga python3 "$A" run-safe deny "$pid" --json > "$NL/o" 2>&1; rc=$?
check "user cancels a chat proposal: denied, nothing run" '[[ -n $pid ]] && [[ $rc == 0 ]] && [[ $(cat "$T/prof") == balanced ]] && [[ $(wc -l < "$FAKE_CALLS") == 1 ]]'
nlga python3 "$A" run-safe actions --json > "$NL/o"
check "cancelled / approved chat proposals leave no pending card" 'python3 -c "import json,sys; assert json.load(open(sys.argv[1]))[\"pending\"]==[]" "$NL/o"'
kill $NMOCK 2>/dev/null

echo "== Quickshell agent panel: chat proposal cards"
check "panel handles the safe_action chat event and refreshes pending safe actions" 'grep -q "m.type === \"safe_action\"" "$Q" && grep -q "root.chatProposed(m.id)" "$Q" && grep -q "function chatProposed(id)" "$Q"'
check "panel renders chat proposals as cards inside the chat" 'grep -q "Repeater { model: root.chatSafe" "$Q" && grep -q "property var chatSafe: root.safePending.filter" "$Q"'
check "chat card has Approve (Snapshot + Run) / Cancel wired to run-safe approve/deny" 'grep -q "Approve (Snapshot + Run)" "$Q" && grep -q "root.safeDecide(\"approve\", modelData.id)" "$Q" && grep -q "root.safeDecide(\"deny\", modelData.id)" "$Q" && grep -q "\[\"graphite-agent\", \"run-safe\", verb, String(id), \"--json\"\]" "$Q"'
check "newest chat proposal card is highlighted" 'grep -q "modelData.id === root.chatSafeNew ? 2 : 1" "$Q"'
check "chat card shows command, risk, snapshot plan, rollback and reason" 'grep -q "why: " "$Q" && grep -q "proposed by the assistant, expires after 10 minutes" "$Q"'
check "panel never approves on its own (no auto approve call)" '! grep -qE "chatProposed[^}]*safeDecide" "$Q"'

echo "agent-os-native-check: $pass passed, $fails failed"
[[ $fails == 0 ]]
