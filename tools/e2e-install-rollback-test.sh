#!/usr/bin/env bash
# GraphiteOS end-to-end install + Btrfs snapshot rollback smoke test (QEMU, headless UEFI).
#
#   tools/e2e-install-rollback-test.sh --iso out/graphite-YYYY.MM.DD-x86_64.iso [--dry-run] ...
#
# Phase 1  autoinstall: boot the ISO kernel with graphite.autorun=<served script>; the script runs
#          graphite-iso-install non-interactively (LUKS2 + Btrfs + Snapper + GRUB + grub-btrfs),
#          reports its exit code on the serial console and powers off.
# Phase 2  first boot of the installed disk (no ISO attached): unlock LUKS and log in over the
#          serial console, run read-only checks: graphite boot-status, graphite diagnose --json,
#          graphite-settings-backend displays|power|updates, snapper list, grub-btrfs menu.
# Phase 3  snapshot + breakage + rollback: labelled Snapper pre-snapshot with the canary
#          /var/lib/graphite-e2e-canary, modify the canary, graphite rollback N, reboot, verify the
#          canary is restored and the GRUB snapshot menu still exists.
#
# See docs/e2e-testing.md. Exit: 0 PASS (or dry run ok), 1 FAIL, 2 usage / missing prerequisite.
set -euo pipefail

PROG=${0##*/}
ISO=""; WORK=""; DISK_SIZE=24; RAM=4096; CPUS=4; METHOD=image
TIMEOUT_INSTALL=5400; TIMEOUT_BOOT=1800; KEEP=0; DRY=0; JSON_REPORT=""
WORK_EXPLICIT=0
USER_NAME=tester; USER_PASS=graphite-test; LUKS_PASS=graphite-luks
CANARY=/var/lib/graphite-e2e-canary
OVMF_CODE=${GRAPHITE_OVMF_CODE:-/usr/share/OVMF/OVMF_CODE_4M.fd}
OVMF_VARS=${GRAPHITE_OVMF_VARS:-/usr/share/OVMF/OVMF_VARS_4M.fd}

usage() {
  cat <<EOF
Usage: $PROG --iso PATH [options]

  --iso PATH               GraphiteOS ISO to test (required)
  --work-dir DIR           working directory (default: a new temporary directory)
  --disk-size GB           virtual disk size in GB, sparse qcow2 (default: 24)
  --ram MB                 guest RAM in MB (default: 4096)
  --cpus N                 guest CPUs (default: 4)
  --install-method M       image (offline image copy, default) or network (pacstrap)
  --timeout SEC            per-phase timeout in seconds (default: 5400 install, 1800 per boot)
  --keep-work              keep the working directory (disk, logs) even on success
  --dry-run                validate inputs, host tools and generated guest scripts; no QEMU
  --json-report PATH       write a structured JSON report
  -h, --help               show this help
EOF
}

die() { echo "$PROG: error: $*" >&2; exit 2; }
note() { printf '%s %s\n' "$(date +%H:%M:%S)" "$*" | tee -a "${LOG_MAIN:-/dev/null}"; }
is_uint() { [[ $1 =~ ^[0-9]+$ ]] && (( $1 > 0 )); }
need_val() { [[ $# -ge 2 && -n $2 ]] || die "$1 needs a value"; }

while [[ $# -gt 0 ]]; do
  case $1 in
    --iso) need_val "$@"; ISO=$2; shift 2 ;;
    --work-dir) need_val "$@"; WORK=$2; WORK_EXPLICIT=1; shift 2 ;;
    --disk-size) need_val "$@"; DISK_SIZE=${2%G}; shift 2 ;;
    --ram) need_val "$@"; RAM=${2%M}; shift 2 ;;
    --cpus) need_val "$@"; CPUS=$2; shift 2 ;;
    --install-method) need_val "$@"; METHOD=$2; shift 2 ;;
    --timeout) need_val "$@"; TIMEOUT_INSTALL=$2; TIMEOUT_BOOT=$2; shift 2 ;;
    --keep-work) KEEP=1; shift ;;
    --dry-run) DRY=1; shift ;;
    --json-report) need_val "$@"; JSON_REPORT=$2; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; die "unknown option: $1" ;;
  esac
done

[[ -n $ISO ]] || { usage >&2; die "--iso PATH is required"; }
[[ -f $ISO ]] || die "ISO not found: $ISO"
[[ -r $ISO ]] || die "ISO not readable: $ISO"
is_uint "$DISK_SIZE" || die "--disk-size must be a positive number of GB"
is_uint "$RAM" || die "--ram must be a positive number of MB"
is_uint "$CPUS" || die "--cpus must be a positive integer"
is_uint "$TIMEOUT_INSTALL" || die "--timeout must be a positive number of seconds"
[[ $METHOD == image || $METHOD == network ]] || die "--install-method must be image or network"
(( DISK_SIZE >= 12 )) || die "--disk-size must be at least 12 (GB)"
ISO=$(readlink -f "$ISO")

if [[ -z $WORK ]]; then
  WORK=$(mktemp -d "${TMPDIR:-/tmp}/graphite-e2e.XXXXXX")
else
  mkdir -p "$WORK"; WORK=$(cd "$WORK" && pwd)
fi
WWW=$WORK/www; KDIR=$WORK/kernel
mkdir -p "$WWW" "$KDIR" "$WORK/logs"
LOG_MAIN=$WORK/logs/e2e.log; : > "$LOG_MAIN"
DISK=$WORK/disk.qcow2; VARS=$WORK/ovmf_vars.fd

# ---------------------------------------------------------------- guest scripts
# Each payload prints "E2E-CHECK: PASS|FAIL <name>" lines and a final "E2E-PHASEn: DONE".
gen_phase1() {
  local host=$1 method=$2
  cat <<EOF
#!/usr/bin/env bash
# E2E phase 1: unattended install (runs as root in the live ISO via graphite.autorun).
set -uo pipefail
HOST=$host
METHOD=$method
say() { echo "E2E: \$*"; }
chk() { if eval "\$2"; then echo "E2E-CHECK: PASS \$1"; else echo "E2E-CHECK: FAIL \$1"; fi; }
finish() { echo "E2E-PHASE1: DONE rc=\$1"; sync; systemctl poweroff; sleep 60; }
say "phase 1 start (method=\$METHOD)"
# the live keyring must be initialised before pacstrap (same wait as tests/autoinstall.sh)
for _ in \$(seq 24); do
  [ "\$(systemctl is-active pacman-init.service)" = active ] && break
  sleep 5
done
if [ "\$(systemctl is-active pacman-init.service)" != active ]; then
  pacman-key --init && pacman-key --populate || say "pacman-key init failed"
fi
PW=\$(umask 077; mktemp); LK=\$(umask 077; mktemp)
printf '%s\n' '$USER_PASS' > "\$PW"; printf '%s\n' '$LUKS_PASS' > "\$LK"
MARGS=()
[ "\$METHOD" = network ] && MARGS+=(--network-install)
DEV=/dev/vda
[ -b "\$DEV" ] || DEV=\$(lsblk -dpno NAME,TYPE | awk '\$2 == "disk" && \$1 !~ /loop|sr/ { print \$1; exit }')
say "installing to \$DEV"
graphite-iso-install "\${MARGS[@]}" --disk "\$DEV" --user '$USER_NAME' --password-file "\$PW" \\
  --luks-pass-file "\$LK" --hostname graphite-e2e --timezone America/Toronto \\
  --profile desktop --serial-console --yes > /tmp/e2e-install.log 2>&1
rc=\$?
tail -n 40 /tmp/e2e-install.log
rm -f "\$PW" "\$LK"
chk "graphite-iso-install exit code 0 (rc=\$rc)" "[ \$rc -eq 0 ]"
chk "installer printed GRAPHITE-INSTALL: OK" "grep -q 'GRAPHITE-INSTALL: OK' /tmp/e2e-install.log"
grep 'GRAPHITE-INSTALL-TIMING' /tmp/e2e-install.log | sed 's/^/E2E: /' || true
if [ "\$METHOD" = image ]; then
  if grep -q 'install method: image' /tmp/e2e-install.log; then say "install method: image"; else say "note: image install fell back (see log)"; fi
fi
finish "\$rc"
EOF
}

gen_guest_common() {
  cat <<'EOF'
# shared helpers for the installed-system phases (run through sudo from the serial login)
set -uo pipefail
chk() { if eval "$2" >/dev/null 2>&1; then echo "E2E-CHECK: PASS $1"; else echo "E2E-CHECK: FAIL $1"; fi; }
info() { echo "E2E: $*"; }
json_field() { python3 -c 'import json,sys; d=json.loads(sys.stdin.read()); print(d.get(sys.argv[1], ""))' "$1" 2>/dev/null || true; }
grub_snapshots_ok() {
  [ -x /etc/grub.d/41_snapshots-btrfs ] || return 1
  grep -qs 'grub-btrfs.cfg' /boot/grub/grub.cfg || grep -qs 'snapshots' /boot/grub/grub.cfg
}
# Snapshot number from "snapper create --print-number" output: the last line that is only digits
# (after dropping CR and surrounding blanks), so stray blank lines, notices or CR do not hide it.
# Prints nothing when there is no such line.
snap_number() {
  tr -d '\r' | awk '{ gsub(/^[[:space:]]+|[[:space:]]+$/, ""); if ($0 ~ /^[0-9]+$/) n = $0 } END { if (n != "") print n }'
}
EOF
}

gen_phase2() {
  cat <<'EOF'
#!/usr/bin/env bash
# E2E phase 2: first boot verification of the installed system (read-only).
EOF
  gen_guest_common
  cat <<'EOF'
info "phase 2 start: $(uname -r)"
chk "root filesystem is Btrfs" '[ "$(findmnt -no FSTYPE /)" = btrfs ]'
chk "root is mounted from the LUKS mapping" 'findmnt -no SOURCE / | grep -q cryptroot'
chk "Snapper snapshots subvolume mounted at /.snapshots" 'mountpoint -q /.snapshots'

bs=$(graphite boot-status --json 2>&1); rc=$?
printf '%s\n' "$bs" | sed 's/^/E2E: boot-status | /'
chk "graphite boot-status exits 0 (rc=$rc)" "[ $rc -eq 0 ]"
chk "graphite boot-status: booted the installed root" 'grep -q "^boot:[[:space:]]*installed root" <<<"$bs"'
chk "graphite boot-status: health now ok" 'grep -q "^health now:[[:space:]]*ok" <<<"$bs"'

dj=$(graphite diagnose --json 2>/dev/null); rc=$?
chk "graphite diagnose --json exits 0 (rc=$rc)" "[ $rc -eq 0 ]"
chk "graphite diagnose --json is a JSON object" 'python3 -c "import json,sys; assert isinstance(json.loads(sys.argv[1]), dict)" "$dj"'
chk "graphite diagnose --json has ok/severity/healthy/checks" 'python3 -c "import json,sys; d=json.loads(sys.argv[1]); assert d[\"ok\"] is True and isinstance(d[\"checks\"], list) and \"severity\" in d and \"healthy\" in d" "$dj"'
info "diagnose: $(printf '%s' "$dj" | json_field summary) [severity=$(printf '%s' "$dj" | json_field severity)]"
if [ -z "$(printf '%s' "$dj" | json_field severity)" ] || [ "$(printf '%s' "$dj" | json_field severity)" = critical ]; then
  echo "E2E-CHECK: FAIL diagnose reports critical severity or no severity"
else
  echo "E2E-CHECK: PASS diagnose severity is present and not critical"
fi

for probe in displays power updates; do
  out=$(graphite-settings-backend "$probe" 2>/dev/null); rc=$?
  chk "graphite-settings-backend $probe exits 0 (rc=$rc)" "[ $rc -eq 0 ]"
  chk "graphite-settings-backend $probe returns ok JSON" 'python3 -c "import json,sys; assert json.loads(sys.argv[1])[\"ok\"] is True" "$out"'
done

sl=$(snapper -c root list 2>&1); rc=$?
printf '%s\n' "$sl" | sed 's/^/E2E: snapper | /'
chk "snapper list works (rc=$rc)" "[ $rc -eq 0 ]"
chk "/etc/grub.d/41_snapshots-btrfs exists and is executable" '[ -x /etc/grub.d/41_snapshots-btrfs ]'
chk "grub.cfg references the grub-btrfs snapshot menu" 'grub_snapshots_ok'
echo "E2E-PHASE2: DONE"
sync; systemctl poweroff
EOF
}

gen_phase3() {
  cat <<'EOF'
#!/usr/bin/env bash
# E2E phase 3: labelled pre-snapshot, simulated breakage, graphite rollback, verify after reboot.
EOF
  gen_guest_common
  cat <<EOF
CANARY=$CANARY
EOF
  cat <<'EOF'
# The phase 3a/3b marker must survive "graphite rollback", which replaces @ with a copy of the
# pre-snapshot. /var/lib lives on @, so a marker there was written after the snapshot and then
# rolled away; the boot after the rollback found no marker and ran 3a again instead of the 3b
# post-reboot checks (live run: "phase 3: FAIL (0 failed, 26 passed)"). /.snapshots is the separate
# top-level subvolume @snapshots, which rollback never touches, so keep the marker there.
STATE_DIR=/.snapshots
STATE=$STATE_DIR/graphite-e2e-state
TOP=$(mktemp -d)
top_mount() { mount -o subvolid=5 "$(findmnt -no SOURCE / | sed 's/\[.*\]//')" "$TOP"; }

if [ ! -f "$STATE" ]; then
  info "phase 3a: create labelled snapshot + canary, break the canary, roll back"
  printf 'good\n' > "$CANARY"
  chk "canary marker created ($CANARY=good)" '[ "$(cat "$CANARY")" = good ]'
  # --print-number (-p): without it snapper create prints nothing, so the number was lost (rc=0, #?)
  out=$(snapper -c root create --print-number -c number -t single -d "graphite-e2e pre-snapshot" 2>/tmp/e2e-snap.err); rc=$?
  n=$(printf '%s\n' "$out" | snap_number)
  chk "labelled Snapper pre-snapshot created (rc=$rc, #${n:-?})" "[ $rc -eq 0 ] && [[ $n =~ ^[0-9]+$ ]]"
  if [ "$rc" -ne 0 ] || ! [[ $n =~ ^[0-9]+$ ]]; then
    printf 'E2E: snapper create stdout: %s\n' "$(printf '%s' "$out" | tr -d '\r' | tr '\n' '|')"
    sed 's/^/E2E: snapper create stderr | /' /tmp/e2e-snap.err 2>/dev/null || true
  fi
  if ! [[ $n =~ ^[0-9]+$ ]]; then echo "E2E-PHASE3: DONE"; sync; systemctl poweroff; sleep 60; exit 0; fi
  # marker on @snapshots (outside @), so it is still there after the rollback + reboot
  if mountpoint -q "$STATE_DIR" && printf '%s\n' "$n" > "$STATE"; then
    chk "phase marker saved outside the rolled-back root ($STATE)" '[ -s "$STATE" ]'
  else
    echo "E2E-CHECK: FAIL phase marker saved outside the rolled-back root ($STATE; $STATE_DIR mounted: $(mountpoint -q "$STATE_DIR" && echo yes || echo no))"
  fi
  chk "snapshot #$n is listed by snapper with its description" 'snapper -c root list | grep -F "graphite-e2e pre-snapshot"'
  /etc/grub.d/41_snapshots-btrfs >/dev/null 2>&1 || true
  chk "GRUB snapshot menu lists snapshots" 'grep -qs "@snapshots/" /boot/grub/grub-btrfs.cfg'
  # simulated bad state change
  printf 'broken\n' > "$CANARY"
  printf 'broken\n' > /etc/graphite-e2e-broken
  chk "canary modified to simulate breakage" '[ "$(cat "$CANARY")" = broken ]'
  rb=$(graphite rollback "$n" 2>&1); rc=$?
  printf '%s\n' "$rb" | sed 's/^/E2E: rollback | /'
  chk "graphite rollback $n exits 0 (rc=$rc)" "[ $rc -eq 0 ]"
  chk "rollback reports the new root" 'grep -q "Rolled back: @ is now a copy of snapshot $n" <<<"$rb"'
  if top_mount; then
    chk "new @ subvolume holds the restored canary (good)" '[ "$(cat "$TOP/@$CANARY" 2>/dev/null)" = good ]'
    chk "new @ subvolume does not hold the breakage file" '[ ! -e "$TOP/@/etc/graphite-e2e-broken" ]'
    chk "old root kept as @.before-rollback-* with the broken canary" 'grep -qsx broken "$TOP"/@.before-rollback-*/"${CANARY#/}"'
    chk "rolled-back @ subvolume is writable" '[[ $(btrfs property get -ts "$TOP/@" ro 2>/dev/null) != *ro=true* ]]'
    umount "$TOP"
  else
    echo "E2E-CHECK: FAIL could not mount the Btrfs top level (subvolid=5)"
  fi
  chk "/etc/grub.d/41_snapshots-btrfs still present after rollback" '[ -x /etc/grub.d/41_snapshots-btrfs ]'
  chk "GRUB snapshot menu still present after rollback" 'grub_snapshots_ok'
  sync; rmdir "$TOP" 2>/dev/null || true
  echo "E2E-PHASE3: REBOOT"
  systemctl reboot
  sleep 120
  exit 0
fi

n=$(snap_number < "$STATE")
info "phase 3b: after rollback to #${n:-?} and reboot"
chk "booted the installed root (not a GRUB snapshot boot)" '! grep -q "@snapshots/" /proc/cmdline'
chk "canary restored to good after rollback + reboot" '[ "$(cat "$CANARY" 2>/dev/null)" = good ]'
chk "breakage file is gone after rollback + reboot" '[ ! -e /etc/graphite-e2e-broken ]'
chk "root is writable after rollback" 'touch /var/lib/.graphite-e2e-w && rm -f /var/lib/.graphite-e2e-w'
bs=$(graphite boot-status 2>&1)
printf '%s\n' "$bs" | sed 's/^/E2E: boot-status | /'
chk "graphite boot-status healthy after rollback" 'grep -q "^health now:[[:space:]]*ok" <<<"$bs"'
chk "snapper list works after rollback" 'snapper -c root list'
chk "snapshot #$n still listed after rollback" 'snapper -c root list | grep -Eq "^[[:space:]]*$n[[:space:]]*[|]"'
chk "GRUB snapshot menu still present after rollback reboot" 'grub_snapshots_ok'
dj=$(graphite diagnose --json 2>/dev/null)
chk "graphite diagnose --json still structured after rollback" 'python3 -c "import json,sys; assert isinstance(json.loads(sys.argv[1])[\"checks\"], list)" "$dj"'
rm -f "$STATE"
echo "E2E-PHASE3: DONE"
sync; systemctl poweroff
EOF
}

# ---------------------------------------------------------------- host helpers
HTTP_PID=""; QEMU_PID=""
cleanup() {
  [[ -n $QEMU_PID ]] && kill "$QEMU_PID" 2>/dev/null || true
  [[ -n $HTTP_PID ]] && kill "$HTTP_PID" 2>/dev/null || true
}
trap cleanup EXIT

# Minimal ISO 9660 reader (no 7z/xorriso needed): extract_iso <iso> <ISO/PATH> <dest>
extract_iso() {
  python3 - "$1" "$2" "$3" <<'PY'
import struct, sys
iso, want, dest = sys.argv[1:4]
f = open(iso, "rb")
f.seek(16 * 2048); pvd = f.read(2048)
if pvd[1:6] != b"CD001":
    sys.exit("not an ISO 9660 image")
root = pvd[156:190]
ext, ln = struct.unpack("<I", root[2:6])[0], struct.unpack("<I", root[10:14])[0]
def entries(ext, ln):
    f.seek(ext * 2048); d = f.read(ln); i = 0
    while i < ln:
        l = d[i]
        if l == 0:
            i = (i // 2048 + 1) * 2048; continue
        e = struct.unpack("<I", d[i + 2:i + 6])[0]; s = struct.unpack("<I", d[i + 10:i + 14])[0]
        nl = d[i + 32]; name = d[i + 33:i + 33 + nl].decode("ascii", "replace")
        yield name.split(";")[0].upper(), e, s, bool(d[i + 25] & 2)
        i += l
parts = [p.upper() for p in want.strip("/").split("/")]
for idx, part in enumerate(parts):
    hit = None
    for name, e, s, isdir in entries(ext, ln):
        # plain ISO 9660 names turn "-" into "_" and add a trailing "." to extension-less names
        if name.rstrip(".").replace("_", "-") == part.rstrip(".").replace("_", "-"):
            hit = (e, s, isdir); break
    if hit is None:
        sys.exit("not found in ISO: " + want)
    ext, ln, isdir = hit
    if idx < len(parts) - 1 and not isdir:
        sys.exit("not a directory in ISO: " + part)
if isdir:
    sys.exit("is a directory: " + want)
f.seek(ext * 2048)
with open(dest, "wb") as o:
    left = ln
    while left > 0:
        b = f.read(min(1 << 20, left))
        if not b:
            break
        o.write(b); left -= len(b)
PY
}

iso_label() { dd if="$1" bs=1 skip=32808 count=32 2>/dev/null | sed 's/[[:space:]]*$//'; }

free_port() { python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()'; }

missing_tools() {
  local miss=() t
  for t in qemu-system-x86_64 qemu-img python3; do command -v "$t" >/dev/null 2>&1 || miss+=("$t"); done
  [[ -f $OVMF_CODE ]] || miss+=("OVMF code ($OVMF_CODE)")
  [[ -f $OVMF_VARS ]] || miss+=("OVMF vars ($OVMF_VARS)")
  printf '%s\n' "${miss[@]}"
}

# Serial driver: drives one QEMU run over its serial console (stdin/stdout pipes).
#   serial_drive LOG TIMEOUT MODE SCRIPT   MODE = live (phase 1) | installed (phase 2/3)
# installed: answers the LUKS passphrase prompt, logs in on the serial getty, waits for the shell
# prompt, then downloads and runs SCRIPT as root. Returns when QEMU exits (guest poweroff/reboot)
# or kills it after TIMEOUT seconds (exit 124).
serial_drive() {
  python3 - "$1" "$2" "$3" "$4" "$5" "$6" "$7" <<'PY'
import os, subprocess, sys, time, re
logname, timeout, mode, url, user, pw, luks = sys.argv[1:8]
timeout = float(timeout)
cmd = os.environ["E2E_QEMU_CMD"].split("\x1f")
log = open(logname, "wb")
p = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
os.set_blocking(p.stdout.fileno(), False)
buf = b""; start = time.monotonic(); timed_out = False
st = {"pw": 0, "stage": "login", "t": 0.0}

def send(s):
    try:
        p.stdin.write(s.encode()); p.stdin.flush()
    except (BrokenPipeError, OSError):
        pass

def tail_text(n=600):
    return buf.decode(errors="replace")[-n:]

while p.poll() is None:
    now = time.monotonic()
    if now - start > timeout:
        timed_out = True; p.kill(); break
    try:
        chunk = p.stdout.read(4096)
    except BlockingIOError:
        chunk = None
    if chunk:
        log.write(chunk); log.flush(); buf += chunk
    else:
        time.sleep(0.2)
    if mode != "installed":
        continue
    text = buf.decode(errors="replace")
    if st["stage"] == "login":
        n = len(re.findall(r"Enter passphrase for|A password is required to access", text))
        if n > st["pw"]:
            st["pw"] = n; time.sleep(1); send(luks + "\r")
        if re.search(r"login:\s*$", tail_text(200)):
            time.sleep(0.5); send(user + "\r"); st["stage"] = "password"; st["t"] = now
    elif st["stage"] == "password":
        if re.search(r"[Pp]assword:\s*$", tail_text(200)):
            time.sleep(0.5); send(pw + "\r"); st["stage"] = "shell"; st["t"] = now
        elif now - st["t"] > 30:
            st["stage"] = "login"; send("\r")
    elif st["stage"] == "shell":
        if re.search(r"[\$#]\s*$", tail_text(200)) and now - st["t"] > 2:
            send("export TERM=dumb; curl -fsS --retry 10 --retry-connrefused " + url +
                 " -o /tmp/e2e-phase.sh && echo '" + pw + "' | sudo -S -p '' bash /tmp/e2e-phase.sh 2>&1;"
                 " echo E2E-\"GUEST\"-CMD-FINISHED\r")
            st["stage"] = "running"
        elif now - st["t"] > 60:
            send("\r"); st["t"] = now
rc = p.wait()
try:
    rest = p.stdout.read()
    if rest:
        log.write(rest)
except Exception:
    pass
log.close()
if timed_out:
    print("TIMEOUT")
    sys.exit(124)
sys.exit(0)
PY
}
# ---------------------------------------------------------------- results
# phase status: PASS | FAIL | SKIPPED | NOT RUN | DRY-RUN
P1=NOT\ RUN; P2=NOT\ RUN; P3=NOT\ RUN
P1_DETAIL=""; P2_DETAIL=""; P3_DETAIL=""
RESULT=FAIL
STARTED=$(date -Is)

count_checks() {  # count_checks LOG -> "pass fail"
  local p f
  p=$(grep -c 'E2E-CHECK: PASS' "$1" 2>/dev/null || true); f=$(grep -c 'E2E-CHECK: FAIL' "$1" 2>/dev/null || true)
  echo "${p:-0} ${f:-0}"
}

write_report() {
  local txt=$WORK/summary.txt
  {
    echo "GraphiteOS E2E install + rollback smoke test"
    echo "iso:            $ISO"
    echo "install method: $METHOD"
    echo "work dir:       $WORK"
    echo "started:        $STARTED"
    echo "finished:       $(date -Is)"
    echo "phase 1 autoinstall:            $P1${P1_DETAIL:+ ($P1_DETAIL)}"
    echo "phase 2 first boot + checks:    $P2${P2_DETAIL:+ ($P2_DETAIL)}"
    echo "phase 3 snapshot + rollback:    $P3${P3_DETAIL:+ ($P3_DETAIL)}"
    echo "RESULT: $RESULT"
  } > "$txt"
  cat "$txt"
  if [[ -n $JSON_REPORT ]]; then
    python3 - "$JSON_REPORT" "$WORK" "$ISO" "$METHOD" "$RESULT" "$STARTED" \
      "$P1" "$P1_DETAIL" "$P2" "$P2_DETAIL" "$P3" "$P3_DETAIL" "$DRY" <<'PY'
import json, os, re, sys, datetime
(out, work, iso, method, result, started, p1, d1, p2, d2, p3, d3, dry) = sys.argv[1:14]
def checks(logs):
    res = []
    for lg in logs:
        path = os.path.join(work, "logs", lg)
        if not os.path.exists(path):
            continue
        with open(path, "rb") as f:
            text = f.read().decode(errors="replace").replace("\r", "")
        for m in re.finditer(r"E2E-CHECK: (PASS|FAIL) ([^\n]*)", text):
            res.append({"status": m.group(1), "name": m.group(2).strip()})
    return res
phases = [
    {"id": 1, "name": "autoinstall", "status": p1, "detail": d1, "log": "logs/phase1-install.log",
     "checks": checks(["phase1-install.log"])},
    {"id": 2, "name": "first-boot-verification", "status": p2, "detail": d2, "log": "logs/phase2-boot.log",
     "checks": checks(["phase2-boot.log"])},
    {"id": 3, "name": "snapshot-rollback", "status": p3, "detail": d3, "log": "logs/phase3a-rollback.log",
     "checks": checks(["phase3a-rollback.log", "phase3b-after-rollback.log"])},
]
rep = {
    "schema": "graphite-e2e-install-rollback/1",
    "tool": "tools/e2e-install-rollback-test.sh",
    "iso": iso,
    "install_method": method,
    "work_dir": work,
    "dry_run": dry == "1",
    "started": started,
    "finished": datetime.datetime.now().astimezone().isoformat(timespec="seconds"),
    "result": result,
    "phases": phases,
}
with open(out, "w") as f:
    json.dump(rep, f, indent=2)
    f.write("\n")
PY
    echo "JSON report: $JSON_REPORT"
  fi
}

finish_and_exit() {
  local rc=$1
  write_report
  cleanup
  if (( KEEP == 0 )) && (( WORK_EXPLICIT == 0 )) && [[ $RESULT == PASS || $RESULT == DRY-RUN ]]; then
    rm -rf "$WORK"
  else
    echo "work dir kept: $WORK"
  fi
  exit "$rc"
}

# ---------------------------------------------------------------- dry run
PORT=$(free_port)
HOST="http://10.0.2.2:$PORT"
gen_phase1 "$HOST" "$METHOD" > "$WWW/phase1.sh"
gen_phase2 > "$WWW/phase2.sh"
gen_phase3 > "$WWW/phase3.sh"

note "ISO: $ISO"
note "work dir: $WORK"
LABEL=$(iso_label "$ISO")
note "ISO volume label: ${LABEL:-?}"

rc_dry=0
for f in phase1 phase2 phase3; do
  if bash -n "$WWW/$f.sh"; then note "guest script $f.sh: bash -n ok"; else note "guest script $f.sh: bash -n FAILED"; rc_dry=1; fi
done
MISS=$(missing_tools || true)
if [[ -n ${MISS//[[:space:]]/} ]]; then
  note "missing host tools: $(tr '\n' ' ' <<< "$MISS")"
  HOST_TOOLS_OK=0
else
  note "host tools: qemu-system-x86_64, qemu-img, python3, OVMF present"
  HOST_TOOLS_OK=1
fi
if extract_iso "$ISO" GRAPHITE/BOOT/X86_64/VMLINUZ-LINUX "$KDIR/vmlinuz-linux" &&
   extract_iso "$ISO" GRAPHITE/BOOT/X86_64/INITRAMFS-LINUX.IMG "$KDIR/initramfs-linux.img"; then
  note "ISO kernel + initramfs extracted (for direct UEFI kernel boot with graphite.autorun)"
  KERNEL_OK=1
else
  note "could not extract the ISO kernel/initramfs (not a GraphiteOS ISO?)"
  KERNEL_OK=0
fi

if (( DRY )); then
  cat <<EOF
Planned run:
  disk:    qemu-img create -f qcow2 $DISK $DISK_SIZE G (sparse)
  phase 1: qemu-system-x86_64 -machine q35 -accel tcg,thread=multi -m $RAM -smp $CPUS (UEFI/OVMF), ISO attached,
           -kernel <ISO vmlinuz> -initrd <ISO initramfs>
           -append "... console=ttyS0,115200 graphite.autorun=$HOST/phase1.sh systemd.mask=sddm.service"
           guest: graphite-iso-install$( [[ $METHOD == network ]] && echo " --network-install") --disk /dev/vda --user $USER_NAME --serial-console --yes; poweroff
           timeout ${TIMEOUT_INSTALL}s
  phase 2: boot $DISK only (no ISO), LUKS + serial login, phase2.sh as root; timeout ${TIMEOUT_BOOT}s
  phase 3: boot $DISK only, phase3.sh: snapper pre-snapshot, break $CANARY, graphite rollback, reboot,
           verify restored canary; timeout ${TIMEOUT_BOOT}s per boot
  http:    python3 -m http.server $PORT serving $WWW (guest reaches it as 10.0.2.2)
EOF
  P1="DRY-RUN"; P2="DRY-RUN"; P3="DRY-RUN"
  if (( rc_dry == 0 && HOST_TOOLS_OK == 1 && KERNEL_OK == 1 )); then
    RESULT="DRY-RUN"; note "dry run: OK"; finish_and_exit 0
  fi
  RESULT=FAIL; note "dry run: FAILED"; finish_and_exit 2
fi

if (( HOST_TOOLS_OK == 0 || KERNEL_OK == 0 || rc_dry != 0 )); then
  RESULT=FAIL; P1_DETAIL="prerequisite missing"; finish_and_exit 2
fi

# ---------------------------------------------------------------- real run
python3 -m http.server "$PORT" --bind 0.0.0.0 --directory "$WWW" > "$WORK/logs/http.log" 2>&1 &
HTTP_PID=$!
sleep 1

qemu_base() {
  QEMU=(qemu-system-x86_64 -machine q35 -accel tcg,thread=multi -cpu max -m "$RAM" -smp "$CPUS"
        -drive "if=pflash,format=raw,readonly=on,file=$OVMF_CODE"
        -drive "if=pflash,format=raw,file=$VARS"
        -drive "file=$DISK,if=virtio,format=qcow2"
        -nic user,model=virtio-net-pci -display none -vga none -device virtio-vga
        -serial stdio -no-reboot -rtc base=utc)
}
join_cmd() { local IFS=$'\x1f'; printf '%s' "${QEMU[*]}"; }

run_qemu() {  # run_qemu LOG TIMEOUT MODE SCRIPT [extra qemu args...]
  local log=$1 tmo=$2 mode=$3 script=$4; shift 4
  qemu_base; QEMU+=("$@")
  E2E_QEMU_CMD=$(join_cmd) serial_drive "$log" "$tmo" "$mode" "$HOST/$script" "$USER_NAME" "$USER_PASS" "$LUKS_PASS"
}

phase_status() {  # phase_status LOG DONE_MARKER -> PASS/FAIL + detail
  local log=$1 marker=$2 p f
  read -r p f <<< "$(count_checks "$log")"
  if grep -q "$marker" "$log" 2>/dev/null && (( f == 0 && p > 0 )); then
    echo "PASS $p checks passed"
  elif ! grep -q "$marker" "$log" 2>/dev/null; then
    echo "FAIL phase did not finish ($p passed, $f failed; see $log)"
  else
    echo "FAIL $f of $((p + f)) checks failed"
  fi
}

# ---- phase 1
note "phase 1: autoinstall (method $METHOD)"
qemu-img create -q -f qcow2 "$DISK" "${DISK_SIZE}G"
cp "$OVMF_VARS" "$VARS"
APPEND="archisobasedir=graphite archisolabel=$LABEL console=tty0 console=ttyS0,115200 graphite.autorun=$HOST/phase1.sh graphite.tz=America/Toronto systemd.mask=sddm.service"
run_qemu "$WORK/logs/phase1-install.log" "$TIMEOUT_INSTALL" live phase1.sh \
  -kernel "$KDIR/vmlinuz-linux" -initrd "$KDIR/initramfs-linux.img" -append "$APPEND" -cdrom "$ISO" || true
read -r P1 P1_DETAIL <<< "$(phase_status "$WORK/logs/phase1-install.log" 'E2E-PHASE1: DONE')"
if [[ $P1 == PASS ]] && ! grep -q 'E2E-PHASE1: DONE rc=0' "$WORK/logs/phase1-install.log"; then
  P1=FAIL; P1_DETAIL="installer exit code was not 0"
fi
note "phase 1: $P1 ($P1_DETAIL)"
grep 'E2E-CHECK' "$WORK/logs/phase1-install.log" | tr -d '\r' | sed 's/^/  /' || true

# ---- phase 2
if [[ $P1 == PASS ]]; then
  note "phase 2: first boot of the installed disk (no ISO)"
  run_qemu "$WORK/logs/phase2-boot.log" "$TIMEOUT_BOOT" installed phase2.sh || true
  read -r P2 P2_DETAIL <<< "$(phase_status "$WORK/logs/phase2-boot.log" 'E2E-PHASE2: DONE')"
  note "phase 2: $P2 ($P2_DETAIL)"
  grep 'E2E-CHECK' "$WORK/logs/phase2-boot.log" | tr -d '\r' | sed 's/^/  /' || true
else
  P2=SKIPPED; P2_DETAIL="phase 1 failed"
fi

# ---- phase 3 (two boots: rollback + reboot, then verification)
if [[ $P2 == PASS ]]; then
  note "phase 3: snapshot, breakage, rollback"
  run_qemu "$WORK/logs/phase3a-rollback.log" "$TIMEOUT_BOOT" installed phase3.sh || true
  if grep -q 'E2E-PHASE3: REBOOT' "$WORK/logs/phase3a-rollback.log"; then
    note "phase 3: reboot after rollback, verifying"
    run_qemu "$WORK/logs/phase3b-after-rollback.log" "$TIMEOUT_BOOT" installed phase3.sh || true
  fi
  read -r a_p a_f <<< "$(count_checks "$WORK/logs/phase3a-rollback.log")"
  read -r b_p b_f <<< "$(count_checks "$WORK/logs/phase3b-after-rollback.log")"
  if grep -q 'E2E-PHASE3: DONE' "$WORK/logs/phase3b-after-rollback.log" 2>/dev/null && (( a_f + b_f == 0 && a_p + b_p > 0 )); then
    P3=PASS; P3_DETAIL="$((a_p + b_p)) checks passed"
  else
    P3=FAIL; P3_DETAIL="$((a_f + b_f)) failed, $((a_p + b_p)) passed; see logs/phase3*.log"
  fi
  note "phase 3: $P3 ($P3_DETAIL)"
  cat "$WORK/logs/phase3a-rollback.log" "$WORK/logs/phase3b-after-rollback.log" 2>/dev/null | grep 'E2E-CHECK' | tr -d '\r' | sed 's/^/  /' || true
else
  P3=SKIPPED; P3_DETAIL="phase 2 did not pass"
fi

if [[ $P1 == PASS && $P2 == PASS && $P3 == PASS ]]; then RESULT=PASS; finish_and_exit 0; fi
RESULT=FAIL; finish_and_exit 1
