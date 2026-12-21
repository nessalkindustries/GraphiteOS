#!/bin/bash
# Encrypted backups: graphite-backup (restic) + Settings backend 'backups' + Backups tab in Settings
# + systemd user units + packaging. Uses mocked restic and systemctl in a temporary HOME; also runs
# a real restic round trip (init/backup/snapshots/restore/verify) when restic is installed.
# Checks 0600 files, no secret leakage, all target types, input validation, retention and schedule.
set -u
cd "$(dirname "$0")/.." || exit 1
ok=0 fails=0; pass() { echo "ok   $1"; ok=$((ok+1)); }; fail() { echo "FAIL $1"; fails=$((fails+1)); }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
B=graphite/bin/graphite-backup
SB=graphite/bin/graphite-settings-backend
M="$T/bin"; mkdir -p "$M" "$T/home" "$T/usb" "$T/usb2"
LOG="$T/log"; : > "$LOG"
PW='Sup3rSecret-pw!'
KID='AKIDEXAMPLE12345'
SEC='wJalrXUtnFEMI/K7MDENG+bPxRfiCYSECRETKEY'

cat > "$M/restic" <<'MOCK'
#!/bin/bash
# mock restic: logs argv and whether secrets arrived via the environment (never their values)
echo "restic $* | pw_env=$([[ -n ${RESTIC_PASSWORD:-} ]] && echo yes || echo no) aws_env=$([[ -n ${AWS_ACCESS_KEY_ID:-} && -n ${AWS_SECRET_ACCESS_KEY:-} ]] && echo yes || echo no)" >> "$MOCK_LOG"
sub=""; for a in "$@"; do [[ $a == -r ]] && { skip=1; continue; }; [[ ${skip:-0} == 1 ]] && { skip=0; continue; }; [[ $a != -* ]] && { sub=$a; break; }; done
if [[ -f "$MOCK_FLAGS/echo_secret" ]]; then echo "mock error mentioning $RESTIC_PASSWORD and ${AWS_SECRET_ACCESS_KEY:-none}" >&2; exit 1; fi
case $sub in
  init) [[ -f "$MOCK_FLAGS/init_exists" ]] && { echo "Fatal: create key in repository at x failed: config file already exists" >&2; exit 1; }; echo "created restic repository" ;;
  backup) echo '{"message_type":"status","percent_done":1}'
          echo '{"message_type":"summary","files_new":5,"files_changed":1,"data_added":4242,"snapshot_id":"0123abcd4567ef89"}' ;;
  forget) ;;
  snapshots) echo '[{"time":"2026-12-20T09:00:00.1-05:00","short_id":"aaaa1111","hostname":"g","paths":["/home/u"],"summary":{"total_bytes_processed":100}},
               {"time":"2026-12-21T09:00:00.1-05:00","short_id":"bbbb2222","hostname":"g","paths":["/home/u"],"summary":{"total_bytes_processed":200}}]' ;;
  restore) echo "restored" ;;
  check) [[ -f "$MOCK_FLAGS/check_fail" ]] && { echo "Fatal: repository contains errors" >&2; exit 1; }; echo "no errors were found" ;;
esac
exit 0
MOCK
cat > "$M/systemctl" <<'MOCK'
#!/bin/bash
echo "systemctl $*" >> "$MOCK_LOG"
state=$(cat "$MOCK_TIMER_STATE" 2>/dev/null || echo disabled)
case "$*" in
  *"enable --now graphite-backup.timer") echo enabled > "$MOCK_TIMER_STATE" ;;
  *"disable --now graphite-backup.timer") echo disabled > "$MOCK_TIMER_STATE" ;;
  *"is-enabled graphite-backup.timer") echo "$state"; [[ $state == enabled ]] || exit 1 ;;
  *list-timers*) if [[ $state == enabled ]]; then echo '[{"unit":"graphite-backup.timer","next":1797900000000000,"last":0}]'; else echo '[]'; fi ;;
esac
exit 0
MOCK
chmod +x "$M/restic" "$M/systemctl"
export MOCK_LOG="$LOG" MOCK_TIMER_STATE="$T/timer" MOCK_FLAGS="$T"
H="$T/home"; CFG="$H/.config/graphite"
b() { HOME=$H XDG_CONFIG_HOME="$H/.config" XDG_STATE_HOME="$H/.local/state" GRAPHITE_BACKUP_RESTIC="$M/restic" \
      GRAPHITE_BACKUP_SYSTEMCTL="$M/systemctl" python3 "$B" "$@" >"$T/out" 2>"$T/err"; echo $?; }
sb() { HOME=$H XDG_CONFIG_HOME="$H/.config" XDG_STATE_HOME="$H/.local/state" GRAPHITE_BACKUP_RESTIC="$M/restic" \
      GRAPHITE_BACKUP_SYSTEMCTL="$M/systemctl" bash "$SB" "$@" >"$T/out" 2>"$T/err"; echo $?; }
js() { python3 -c "import json,sys; d=json.load(sys.stdin); sys.exit(0 if ($1) else 1)"; }
leaks() { grep -rqF -- "$PW" "$T/out" "$T/err" "$LOG" "$H/.local/state" 2>/dev/null || grep -rqF -- "$SEC" "$T/out" "$T/err" "$LOG" 2>/dev/null || grep -rqF -- "$KID" "$T/out" "$T/err" "$LOG" 2>/dev/null; }
noleak() { leaks && fail "$1: a secret appeared in output or logs" || pass "$1: no secret in output or logs"; }
mode() { stat -c %a "$1" 2>/dev/null; }

# ---- status before configuration
rc=$(b status --json)
[[ $rc == 0 ]] && js 'd["ok"] and d["configured"] is False and d["last"] is None' < "$T/out" && pass "status --json before configuration" || fail "status unconfigured: rc=$rc $(cat "$T/out")"
rc=$(b run); [[ $rc != 0 ]] && grep -q 'not configured' "$T/err" && pass "run before configuration fails clearly" || fail "run unconfigured: $rc $(cat "$T/err")"

# ---- configure: local
rc=$(printf '%s\n' "$PW" | b configure --type local --target "$T/usb" --password-stdin --allow-same-filesystem)
[[ $rc == 0 ]] && pass "configure local (password on stdin)" || fail "configure local: rc=$rc $(cat "$T/err")"
[[ $(mode "$CFG/backup.json") == 600 ]] && pass "backup.json is 0600" || fail "backup.json mode $(mode "$CFG/backup.json")"
[[ $(mode "$CFG/backup.env") == 600 ]] && pass "backup.env is 0600" || fail "backup.env mode $(mode "$CFG/backup.env")"
grep -qF "$PW" "$CFG/backup.env" && pass "password stored in backup.env" || fail "password not stored"
! grep -qF "$PW" "$CFG/backup.json" && pass "password not stored in backup.json" || fail "password in backup.json"
noleak "configure"
umask_before=$(umask); umask 000
rc=$(printf '%s\n' "$PW" | b configure --type local --target "$T/usb" --password-stdin --allow-same-filesystem)
umask "$umask_before"
[[ $(mode "$CFG/backup.json") == 600 && $(mode "$CFG/backup.env") == 600 ]] && pass "0600 kept even with umask 000 and on update" || fail "mode after update"
rc=$(b configure --type local --target "$T/usb" --keep-weekly 2)
[[ $rc == 0 ]] && grep -q '"weekly": 2' "$CFG/backup.json" && grep -qF "$PW" "$CFG/backup.env" && pass "reconfigure same target keeps the stored password" || fail "reconfigure: $rc $(cat "$T/err")"
rc=$(b configure --type local --target "$T/usb2"); [[ $rc == 2 ]] && pass "new target without a password is rejected" || fail "new target no pw: $rc"

# same-filesystem warning
rc=$(printf '%s\n' "$PW" | b configure --type local --target "$T/usb" --password-stdin)
[[ $rc == 0 ]] && grep -q 'same disk' "$T/out" && pass "configure warns when the target is on the same disk as /" || fail "same fs warn: $(cat "$T/out")"
rc=$(b run); [[ $rc != 0 ]] && grep -q 'same disk' "$T/err" && pass "run refuses a same-disk target unless allowed" || fail "same fs run: $rc $(cat "$T/err")"
js 'd["result"] == "failed"' < "$H/.local/state/graphite/backup-last.json" && pass "failed run recorded in backup-last.json" || fail "failed state"
printf '%s\n' "$PW" | b configure --type local --target "$T/usb" --password-stdin --allow-same-filesystem >/dev/null
rc=$(printf '%s\n' "$PW" | b configure --type local --target "$T/does-not-exist" --password-stdin); [[ $rc == 2 ]] && pass "local target must exist" || fail "missing local: $rc"
mkdir -p "$T/ro"; chmod 555 "$T/ro"
if [[ $(id -u) != 0 ]]; then rc=$(printf '%s\n' "$PW" | b configure --type local --target "$T/ro" --password-stdin); [[ $rc == 2 ]] && pass "local target must be writable" || fail "readonly local: $rc"; else pass "local target must be writable (skipped as root)"; fi
chmod 755 "$T/ro"

# ---- status, masking, dry-run
rc=$(b status --json); js 'd["configured"] and d["type"] == "local" and d["password_set"] and d["restic_installed"]' < "$T/out" && pass "status --json configured" || fail "status: $(cat "$T/out")"
noleak "status --json"
rc=$(b status); noleak "status (text)"
: > "$LOG"; rc=$(b run --dry-run)
[[ $rc == 0 ]] && grep -q 'backup --json .*--dry-run' "$T/out" && pass "run --dry-run shows the restic commands" || fail "dry-run: $rc $(cat "$T/out") $(cat "$T/err")"
noleak "run --dry-run"
! grep -q 'forget' "$LOG" && pass "run --dry-run does not prune" || fail "dry-run pruned"
for p in .cache node_modules .local/share/Trash .local/share/Steam/steamapps '*.tmp' target build; do
  grep -qF -- "--exclude $p" "$T/out" || { fail "default exclude missing: $p"; break; }
done; grep -qF -- '--exclude build' "$T/out" && pass "smart default excludes present"
rc=$(b init --dry-run --json); js 'd["ok"] and d["dry_run"]' < "$T/out" && pass "init --dry-run --json" || fail "init dry: $(cat "$T/out")"

# ---- init / run / prune / state
: > "$LOG"; rc=$(b init); [[ $rc == 0 ]] && grep -q 'restic -r .* init | pw_env=yes' "$LOG" && pass "init runs restic init with the password in the environment" || fail "init: $rc $(cat "$LOG")"
! grep -qF -- "$PW" "$LOG" && pass "password never on the restic command line" || fail "password in argv"
touch "$T/init_exists"; rc=$(b init --json); rm -f "$T/init_exists"; [[ $rc == 0 ]] && grep -q 'already exists' "$T/out" && pass "init on an existing repository is fine" || fail "init exists: $(cat "$T/out")"
: > "$LOG"; rc=$(b run --json)
[[ $rc == 0 ]] && js 'd["ok"] and d["snapshot"] == "0123abcd4567ef89"' < "$T/out" && pass "run backs up and reports the snapshot" || fail "run: $rc $(cat "$T/out") $(cat "$T/err")"
grep -q 'forget --prune --keep-daily 7 --keep-weekly 2 --keep-monthly 6' "$LOG" && pass "retention: forget --prune with keep-daily/weekly/monthly" || fail "prune: $(cat "$LOG")"
js 'd["result"] == "ok" and d["snapshot"] == "0123abcd4567ef89" and d["time"]' < "$H/.local/state/graphite/backup-last.json" && pass "last run recorded in backup-last.json" || fail "state: $(cat "$H/.local/state/graphite/backup-last.json")"
[[ $(mode "$H/.local/state/graphite/backup-last.json") == 600 ]] && pass "backup-last.json is 0600" || fail "state mode"
noleak "run"
rc=$(b status --json); js 'd["last"]["result"] == "ok"' < "$T/out" && pass "status shows the last backup" || fail "status last"
rc=$(printf '%s\n' "$PW" | b configure --type local --target "$T/usb" --password-stdin --allow-same-filesystem --keep-daily 3 --keep-weekly 2 --keep-monthly 1)
: > "$LOG"; b run >/dev/null; grep -q 'keep-daily 3 --keep-weekly 2 --keep-monthly 1' "$LOG" && pass "custom retention counts are used" || fail "custom keep"

# ---- error paths with secrets in restic output
touch "$T/echo_secret"; rc=$(b run --json); [[ $rc != 0 ]] && grep -q '"ok": false' "$T/out" && pass "restic failure reported as JSON error" || fail "echo secret rc=$rc"; rm -f "$T/echo_secret"
noleak "restic error echoing the password"
touch "$T/echo_secret"; rc=$(b snapshots); noleak "snapshots error"; rm -f "$T/echo_secret"
touch "$T/echo_secret"; rc=$(b verify); noleak "verify error"; rm -f "$T/echo_secret"
touch "$T/check_fail"; rc=$(b verify --json); rm -f "$T/check_fail"; [[ $rc != 0 ]] && pass "verify reports a failed check" || fail "verify fail rc=$rc"

# ---- snapshots / restore / verify
rc=$(b snapshots --json)
js 'd["ok"] and [s["id"] for s in d["snapshots"]] == ["bbbb2222", "aaaa1111"]' < "$T/out" && pass "snapshots --json (newest first)" || fail "snapshots: $(cat "$T/out")"
: > "$LOG"; rc=$(b restore --snapshot bbbb2222 --target "$H/restore-1"); [[ $rc == 0 ]] && grep -q "restore bbbb2222 --target $H/restore-1" "$LOG" && pass "restore by snapshot id" || fail "restore: $rc $(cat "$T/err")"
: > "$LOG"; rc=$(b restore --snapshot latest --target "$H/restore-2" --dry-run); [[ $rc == 0 ]] && grep -q 'restore latest .* --dry-run' "$LOG" && pass "restore latest --dry-run" || fail "restore latest: $rc"
: > "$LOG"; rc=$(b verify); [[ $rc == 0 ]] && grep -q 'check --read-data-subset=5%' "$LOG" && pass "verify runs restic check --read-data-subset=5%" || fail "verify: $rc"
rc=$(b verify --dry-run --json); js 'd["dry_run"] and "read-data-subset=5%" in d["command"]' < "$T/out" && pass "verify --dry-run" || fail "verify dry"

# ---- schedule
: > "$LOG"; rc=$(b schedule enable --json); [[ $rc == 0 ]] && grep -q 'systemctl --user enable --now graphite-backup.timer' "$LOG" && js 'd["schedule"]["enabled"] and d["schedule"]["next"]' < "$T/out" && pass "schedule enable" || fail "sched enable: $rc $(cat "$T/out")"
rc=$(b status --json); js 'd["schedule"]["enabled"]' < "$T/out" && pass "status shows the enabled schedule + next run" || fail "status sched"
rc=$(b schedule status); grep -q 'Daily backups are on' "$T/out" && pass "schedule status" || fail "sched status: $(cat "$T/out")"
: > "$LOG"; rc=$(b schedule disable); [[ $rc == 0 ]] && grep -q 'disable --now graphite-backup.timer' "$LOG" && pass "schedule disable" || fail "sched disable"
rc=$(b schedule bogus); [[ $rc == 2 ]] && pass "schedule rejects unknown action" || fail "sched bogus: $rc"

# ---- sftp + s3
rc=$(printf '%s\n' "$PW" | b configure --type sftp --target sftp:alice@nas.local:/volume1/graphite --password-stdin)
[[ $rc == 0 ]] && pass "configure sftp" || fail "sftp: $rc $(cat "$T/err")"
rc=$(b status --json); js 'd["type"] == "sftp" and d["target"] == "sftp:a***@nas.local:/volume1/graphite"' < "$T/out" && pass "sftp destination is masked in status" || fail "sftp mask: $(cat "$T/out")"
: > "$LOG"; rc=$(b run); [[ $rc == 0 ]] && grep -q 'restic -r sftp:alice@nas.local:/volume1/graphite backup' "$LOG" && pass "sftp backup runs" || fail "sftp run: $rc $(cat "$T/err")"
rc=$(printf '%s\n%s\n%s\n' "$PW" "$KID" "$SEC" | b configure --type s3 --target s3:https://acct123.r2.cloudflarestorage.com/mybucket/laptop --password-stdin --s3-key-id-stdin --s3-secret-stdin)
[[ $rc == 0 ]] && pass "configure s3 / R2 (password + keys on stdin)" || fail "s3: $rc $(cat "$T/err")"
[[ $(mode "$CFG/backup.env") == 600 ]] && grep -q '^AWS_SECRET_ACCESS_KEY=' "$CFG/backup.env" && pass "s3 keys stored in backup.env (0600)" || fail "s3 env"
! grep -qF "$SEC" "$CFG/backup.json" && pass "s3 keys not stored in backup.json" || fail "s3 key in json"
rc=$(b status --json); js 'd["type"] == "s3" and d["s3_keys_set"] and "mybucket" not in d["target"]' < "$T/out" && pass "s3 destination is masked in status" || fail "s3 mask: $(cat "$T/out")"
noleak "s3 status"
: > "$LOG"; rc=$(b run --json); [[ $rc == 0 ]] && grep -q 'aws_env=yes' "$LOG" && pass "s3 backup passes keys through the environment" || fail "s3 run: $rc $(cat "$T/err") $(cat "$LOG")"
noleak "s3 run"
rc=$(b run --dry-run); noleak "s3 dry-run"
rc=$(printf '%s\n' "$PW" | env AWS_ACCESS_KEY_ID=$KID AWS_SECRET_ACCESS_KEY=$SEC HOME=$H GRAPHITE_BACKUP_RESTIC="$M/restic" GRAPHITE_BACKUP_SYSTEMCTL="$M/systemctl" python3 "$B" configure --type s3 --target s3:https://s3.us-east-1.amazonaws.com/bucketx --password-stdin >"$T/out" 2>"$T/err"; echo $?)
[[ $rc == 0 ]] && pass "configure s3 with keys from the environment" || fail "s3 env keys: $rc $(cat "$T/err")"
noleak "s3 env keys"
rc=$(printf '%s\n' "$PW" | b configure --type s3 --target s3:https://s3.example.com/other --password-stdin)
[[ $rc == 2 ]] && pass "s3 without keys is rejected" || fail "s3 no keys: $rc"

# ---- bad / injection input
bad_configure() { # desc, args...
  local d=$1; shift; local rc; rc=$(printf '%s\n' "$PW" | b configure --password-stdin "$@"); [[ $rc == 2 ]] && pass "rejects $d" || fail "accepted $d (rc=$rc)"; }
bad_configure "local relative path" --type local --target relative/dir
bad_configure "local path with .." --type local --target "$T/usb/../usb"
bad_configure "local path starting with -" --type local --target -rf
bad_configure "local path with ;" --type local --target "$T/usb;rm"
bad_configure "local path with \$( )" --type local --target "$T/usb/\$(id)"
bad_configure "local path with backtick" --type local --target "$T/usb/\`id\`"
bad_configure "local path with space" --type local --target "$T/us b"
bad_configure "sftp with shell chars" --type sftp --target 'sftp:a@h:/x;reboot'
bad_configure "sftp without user" --type sftp --target 'sftp:host:/x'
bad_configure "sftp with .." --type sftp --target 'sftp:a@h:/x/../../etc'
bad_configure "sftp bad port" --type sftp --target 'sftp:a@h:99999:/x'
bad_configure "s3 without https" --type s3 --target 's3:http://h/bucket'
bad_configure "s3 with credentials in URL" --type s3 --target 's3:https://key:secret@h/bucket'
bad_configure "s3 without bucket" --type s3 --target 's3:https://h.example.com'
bad_configure "s3 with pipe" --type s3 --target 's3:https://h.example.com/b|x'
bad_configure "unknown type" --type ftp --target /x
bad_configure "keep-daily 0" --type local --target "$T/usb" --allow-same-filesystem --keep-daily 0
bad_configure "keep-weekly -1" --type local --target "$T/usb" --allow-same-filesystem --keep-weekly -1
bad_configure "keep-monthly abc" --type local --target "$T/usb" --allow-same-filesystem --keep-monthly abc
bad_configure "exclude with .." --type local --target "$T/usb" --allow-same-filesystem --exclude '../x'
bad_configure "include relative" --type local --target "$T/usb" --allow-same-filesystem --include 'rel'
rc=$(printf 'short\n' | b configure --type local --target "$T/usb" --password-stdin --allow-same-filesystem); [[ $rc == 2 ]] && pass "rejects a password shorter than 8 characters" || fail "short pw: $rc"
rc=$(b configure --type local --target "$T/usb" --password-file relative.txt); [[ $rc == 2 ]] && pass "rejects a relative --password-file" || fail "relative pwfile"
badrestore() { local d=$1; shift; local rc; rc=$(b restore "$@"); [[ $rc == 2 ]] && pass "restore rejects $d" || fail "restore accepted $d (rc=$rc)"; }
badrestore "snapshot id with shell chars" --snapshot 'aaaa1111;id' --target "$H/r"
badrestore "snapshot option injection" --snapshot --target --target "$H/r"
badrestore "non-hex snapshot id" --snapshot zzzz1111 --target "$H/r"
badrestore "relative restore folder" --snapshot latest --target restore
badrestore "restore folder with .." --snapshot latest --target "$H/../r"
badrestore "restore over the home folder" --snapshot latest --target "$H"
badrestore "restore over /" --snapshot latest --target /
rc=$(b frobnicate); [[ $rc == 2 ]] && pass "unknown command exits 2" || fail "unknown cmd: $rc"
rc=$(b status --json --bogus); [[ $rc == 2 ]] && js 'd["ok"] is False' < "$T/out" && pass "unknown option with --json gives a JSON error" || fail "bogus opt: $rc $(cat "$T/out")"
! grep -rn 'shell=True\|os\.system\|os\.popen' "$B" >/dev/null && pass "graphite-backup never invokes a shell" || fail "shell invocation"
head -1 "$B" | grep -q python3 && pass "graphite-backup is Python" || fail "shebang"

# ---- Settings backend
printf '%s\n' "$PW" | b configure --type local --target "$T/usb" --password-stdin --allow-same-filesystem >/dev/null
rc=$(sb backups status); js 'd["ok"] and d["configured"]' < "$T/out" && pass "backend: backups status" || fail "backend status: $(cat "$T/out")"
rc=$(sb backups snapshots); js 'd["ok"] and len(d["snapshots"]) == 2' < "$T/out" && pass "backend: backups snapshots" || fail "backend snapshots: $(cat "$T/out")"
rc=$(sb backups run); js 'd["ok"]' < "$T/out" && pass "backend: backups run" || fail "backend run: $(cat "$T/out") $(cat "$T/err")"
rc=$(sb backups verify); js 'd["ok"]' < "$T/out" && pass "backend: backups verify" || fail "backend verify"
rc=$(sb backups schedule enable); js 'd["ok"] and d["schedule"]["enabled"]' < "$T/out" && pass "backend: backups schedule enable" || fail "backend sched"
rc=$(sb backups schedule disable); js 'd["ok"] and not d["schedule"]["enabled"]' < "$T/out" && pass "backend: backups schedule disable" || fail "backend sched off"
rc=$(printf '%s\n' "$PW" | sb backups configure --type local --target "$T/usb2" --allow-same-filesystem); js 'd["ok"]' < "$T/out" && pass "backend: backups configure (password on stdin)" || fail "backend configure: $(cat "$T/out")"
rc=$(printf '%s\n%s\n%s\n' "$PW" "$KID" "$SEC" | sb backups configure --type s3 --target s3:https://acct.r2.cloudflarestorage.com/bk); js 'd["ok"] and d["type"] == "s3"' < "$T/out" && pass "backend: backups configure s3 (secrets on stdin)" || fail "backend s3: $(cat "$T/out")"
grep -qF "$SEC" "$CFG/backup.env" && pass "backend: s3 secret stored" || fail "backend s3 secret"
noleak "backend"
rc=$(sb backups restore bbbb2222 "$H/restore-3" --dry-run); js 'd["ok"] and d["dry_run"]' < "$T/out" && pass "backend: backups restore" || fail "backend restore: $(cat "$T/out")"
rc=$(sb backups configure --type local --target "$T/usb" --password "$PW"); [[ $rc == 2 ]] && pass "backend: secrets in arguments are refused" || fail "backend argv secret: $rc"
rc=$(sb backups restore 'x;id' "$H/r"); [[ $rc == 2 ]] && pass "backend: bad snapshot id rejected" || fail "backend bad snap: $rc"
rc=$(sb backups restore latest "$H/../r"); [[ $rc == 2 ]] && pass "backend: restore folder with .. rejected" || fail "backend ..: $rc"
rc=$(sb backups schedule weekly); [[ $rc == 2 ]] && pass "backend: bad schedule action rejected" || fail "backend sched bad: $rc"
rc=$(sb backups dance); [[ $rc == 2 ]] && pass "backend: unknown backups command rejected" || fail "backend unknown: $rc"
rc=$(sb backups run --force); [[ $rc == 2 ]] && pass "backend: unexpected run option rejected" || fail "backend run opt: $rc"

# ---- systemd units
S=graphite/assets/systemd/user/graphite-backup.service; U=graphite/assets/systemd/user/graphite-backup.timer
grep -qx 'Type=oneshot' $S && grep -qx 'ExecStart=/usr/bin/graphite-backup run' $S && grep -qx 'Nice=15' $S && grep -qx 'IOSchedulingClass=idle' $S && pass "service: oneshot, graphite-backup run, Nice=15, idle IO" || fail "service content"
grep -qx 'OnCalendar=daily' $U && grep -qx 'Persistent=true' $U && grep -qx 'RandomizedDelaySec=15m' $U && grep -qx 'WantedBy=timers.target' $U && pass "timer: daily, persistent, 15m randomized delay, timers.target" || fail "timer content"
if command -v systemd-analyze >/dev/null; then
  out=$(systemd-analyze verify --user "$PWD/$S" "$PWD/$U" 2>&1 | grep -v 'graphite-backup is not executable\|/run/systemd' )
  [[ -z $out ]] && pass "systemd-analyze verify: units parse cleanly" || fail "systemd-analyze: $out"
else echo "skip systemd-analyze (not installed)"; fi

# ---- QML Backups tab
Q=graphite/config/quickshell/graphite-settings/shell.qml
python3 - "$Q" <<'PY' && pass "Settings QML balanced (strings + comments skipped)" || fail "QML unbalanced"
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
grep -q '\["backups", "Backups"' "$Q" && grep -q 'root.page === "backups"' "$Q" && pass "Backups tab in the sidebar and wired" || fail "backups tab"
for t in 'Back Up Now' 'Verify Integrity' 'Configure Target' 'Snapshots' 'Local USB / disk' 'NAS (SFTP)' 'S3 / Cloudflare R2' 'Restore preview'; do
  grep -qF "$t" "$Q" && pass "Backups tab has: $t" || fail "Backups tab missing: $t"
done
grep -q 'Field { id: bkPw; secret: true' "$Q" && grep -q 'Field { id: bkKey; secret: true' "$Q" && grep -q 'Field { id: bkSecret; secret: true' "$Q" && pass "password and key fields are masked" || fail "masked fields"
grep -q 'root.actStdin(args, secret' "$Q" && pass "configure secrets sent over stdin" || fail "configure stdin"
grep -q 'bkPw.text = ""; bkKey.text = ""; bkSecret.text = ""' "$Q" && pass "secret fields are cleared after saving" || fail "clear fields"
for p in appearance displays wifi bluetooth audio power updates store apps about; do grep -q "\[\"$p\", " "$Q" && pass "existing page kept: $p" || fail "page $p lost"; done
! grep -rqE 'pkill -x qs|pgrep -x qs' graphite/config/quickshell/graphite-settings "$B" "$SB" && pass "no forbidden pkill/pgrep -x qs" || fail "forbidden qs kill"

# ---- CLI, packaging, migration, docs
grep -q 'backup|backups)' graphite/bin/graphite && HOME=$H ./graphite/bin/graphite backup status --json | js 'd["ok"]' && pass "'graphite backup' runs graphite-backup" || fail "graphite backup wiring"
grep -qx restic graphite/packages/base.txt && pass "restic in packages/base.txt" || fail "restic missing from base.txt"
awk 'NF != 1 && !/^#/ { bad=1 } END { exit bad }' graphite/packages/base.txt && pass "base.txt: one package per line" || fail "base.txt format"
[[ $(grep -cx restic graphite/packages/base.txt) == 1 ]] && pass "restic listed once" || fail "restic duplicated"
P=graphite/pkgs/graphite-config/PKGBUILD
[[ $(sed -n 's/^pkgrel=//p' $P) -ge 42 ]] && pass "graphite-config pkgrel >= 42" || fail "pkgrel"
grep -q 'usr/lib/systemd/user' $P && grep -q 'graphite-backup.timer' $P && pass "PKGBUILD installs the user units" || fail "pkgbuild units"
grep -q 'for f in "$src"/bin/\*' $P && pass "PKGBUILD installs every bin/ script (graphite-backup included)" || fail "pkgbuild bin"
MIG=$(ls graphite/migrations/1798100000.sh 2>/dev/null); [[ -n $MIG ]] && grep -q 000143e1e3c12057b9280406c7b940faa3f3331df574057511dec7bf41d3b133 $MIG && pass "migration updates the Settings window for existing users" || fail "migration"
[[ -f docs/backups.md ]] && grep -q 'backup.env' docs/backups.md && pass "docs/backups.md" || fail "docs"
git diff --quiet origin/main -- graphite/agent graphite/pkgs/graphite-agent graphite/assets/quickshell/graphite-welcome 2>/dev/null && pass "parallel-PR paths untouched" || fail "touched parallel paths"

# ---- real restic round trip (only if restic is installed)
if command -v restic >/dev/null; then
  R="$T/real"; mkdir -p "$R/home/docs" "$R/repo" "$R/home/.cache"
  echo hello > "$R/home/docs/a.txt"; echo cache > "$R/home/.cache/c"
  rb() { HOME="$R/home" XDG_CONFIG_HOME="$R/home/.config" XDG_STATE_HOME="$R/home/.local/state" GRAPHITE_BACKUP_SYSTEMCTL="$M/systemctl" python3 "$B" "$@" >"$T/out" 2>"$T/err"; echo $?; }
  rc=$(printf '%s\n' "$PW" | rb configure --type local --target "$R/repo" --password-stdin --allow-same-filesystem --include "$R/home")
  rc2=$(rb init); [[ $rc == 0 && $rc2 == 0 && -f $R/repo/config ]] && pass "real restic: init created an encrypted repository" || fail "real init: $rc $rc2 $(cat "$T/err")"
  rc=$(rb run --json); [[ $rc == 0 ]] && pass "real restic: run" || fail "real run: $(cat "$T/err")"
  rc=$(rb snapshots --json); sid=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["snapshots"][0]["id"])' < "$T/out" 2>/dev/null)
  [[ -n $sid ]] && pass "real restic: snapshots lists $sid" || fail "real snapshots: $(cat "$T/out")"
  rc=$(rb restore --snapshot latest --target "$R/restore"); [[ $rc == 0 && $(cat "$R/restore$R/home/docs/a.txt" 2>/dev/null) == hello ]] && pass "real restic: restore brings the file back" || fail "real restore: $rc $(cat "$T/err")"
  [[ ! -e "$R/restore$R/home/.cache/c" ]] && pass "real restic: .cache excluded" || fail "real exclude"
  rc=$(rb verify); [[ $rc == 0 ]] && pass "real restic: verify" || fail "real verify: $(cat "$T/err")"
  ! grep -rqF "$PW" "$R/repo" && pass "real restic: password not stored in plain text in the repository" || fail "real repo leak"
  grep -rqF hello "$R/repo/data" 2>/dev/null && fail "real restic: file content stored in plain text" || pass "real restic: data stored encrypted"
else echo "skip real restic round trip (restic not installed)"; fi

echo "backup-check ok=$ok fails=$fails"; exit $((fails>0))
