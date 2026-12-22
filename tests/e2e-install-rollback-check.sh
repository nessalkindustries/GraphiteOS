#!/usr/bin/env bash
# Structural tests for tools/e2e-install-rollback-test.sh (no QEMU, no ISO needed).
# CLI parsing, --help, --dry-run, missing ISO / bad option errors, bash -n on the generated
# phase 1/2/3 guest payloads, JSON report schema, and that every GraphiteOS command the guest
# payloads call really exists in this repo with the subcommands they use.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
ok=0; fails=0
pass() { echo "ok   $1"; ok=$((ok + 1)); }
fail() { echo "FAIL $1"; fails=$((fails + 1)); }
check() { if eval "$2" >/dev/null 2>&1; then pass "$1"; else fail "$1"; fi; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
TOOL=tools/e2e-install-rollback-test.sh

# A tiny but valid ISO 9660 image (PVD + root dir) so the dry run can read a volume label and
# extract the kernel/initramfs without a real 8 GiB ISO. Names use the plain ISO 9660 form
# ("-" stored as "_").
make_fake_iso() {
  python3 - "$1" <<'PY'
import struct, sys
SEC = 2048
def rec(name, ext, size, isdir):
    n = name.encode()
    r = bytes([33 + len(n) + (0 if len(n) % 2 else 1)]) + b"\0" + struct.pack("<I", ext) + struct.pack(">I", ext)
    r += struct.pack("<I", size) + struct.pack(">I", size) + b"\0" * 7 + bytes([2 if isdir else 0]) + b"\0\0"
    r += b"\1\0" + b"\0\1" + bytes([len(n)]) + n
    if len(n) % 2 == 0:
        r += b"\0"
    return r
def dirblk(self_ext, parent_ext, kids):
    d = rec("\0", self_ext, SEC, True) + rec("\1", parent_ext, SEC, True)
    for k in kids:
        d += rec(*k)
    return d.ljust(SEC, b"\0")
img = bytearray(SEC * 40)
pvd = bytearray(SEC); pvd[0] = 1; pvd[1:6] = b"CD001"; pvd[6] = 1
pvd[40:72] = b"GRAPHITE_TEST".ljust(32)
pvd[156:190] = rec("\0", 20, SEC, True)
img[16 * SEC:17 * SEC] = pvd
term = bytearray(SEC); term[0] = 255; term[1:6] = b"CD001"; term[6] = 1
img[17 * SEC:18 * SEC] = term
img[20 * SEC:21 * SEC] = dirblk(20, 20, [("GRAPHITE", 21, SEC, True)])
img[21 * SEC:22 * SEC] = dirblk(21, 20, [("BOOT", 22, SEC, True)])
img[22 * SEC:23 * SEC] = dirblk(22, 21, [("X86_64", 23, SEC, True)])
img[23 * SEC:24 * SEC] = dirblk(23, 22, [("VMLINUZ_LINUX.;1", 24, 16, False), ("INITRAMFS_LINUX.IMG;1", 25, 16, False)])
img[24 * SEC:24 * SEC + 16] = b"fake-vmlinuz" + b"\0" * 4
img[25 * SEC:25 * SEC + 16] = b"fake-initramfs" + b"\0" * 2
open(sys.argv[1], "wb").write(img)
PY
}
make_fake_iso "$T/fake.iso"

# ---- files
check "tool exists and is executable" '[ -x "$TOOL" ]'
check "tool uses set -euo pipefail" 'grep -q "^set -euo pipefail" "$TOOL"'
check "tool passes bash -n" 'bash -n "$TOOL"'
check "docs/e2e-testing.md exists" '[ -s docs/e2e-testing.md ]'
check "PR scope: tool only writes under tools/, tests/, docs/ (no graphite/ changes needed)" '! grep -Eq "graphite/(pkgs|bin)/[^ ]*[[:space:]]*>" "$TOOL"'

# ---- CLI
out=$($TOOL --help 2>&1); rc=$?
[[ $rc == 0 ]] && grep -q -- '--dry-run' <<<"$out" && pass "--help exits 0 and lists options" || fail "--help (rc=$rc)"
for opt in --iso --work-dir --disk-size --ram --cpus --install-method --timeout --keep-work --dry-run --json-report; do
  grep -q -- "$opt" <<<"$out" && pass "--help documents $opt" || fail "--help missing $opt"
done
$TOOL >/dev/null 2>&1; rc=$?
[[ $rc == 2 ]] && pass "no arguments -> exit 2" || fail "no arguments rc=$rc"
$TOOL --dry-run >/dev/null 2>&1; rc=$?
[[ $rc == 2 ]] && pass "--dry-run without --iso -> exit 2" || fail "--dry-run without --iso rc=$rc"
out=$($TOOL --iso "$T/missing.iso" --dry-run 2>&1); rc=$?
[[ $rc == 2 ]] && grep -q 'ISO not found' <<<"$out" && pass "missing ISO -> exit 2 with 'ISO not found'" || fail "missing ISO rc=$rc: $out"
$TOOL --iso "$T/fake.iso" --bogus >/dev/null 2>&1; rc=$?
[[ $rc == 2 ]] && pass "unknown option -> exit 2" || fail "unknown option rc=$rc"
$TOOL --iso "$T/fake.iso" --install-method squash --dry-run >/dev/null 2>&1; rc=$?
[[ $rc == 2 ]] && pass "invalid --install-method -> exit 2" || fail "invalid method rc=$rc"
$TOOL --iso "$T/fake.iso" --ram abc --dry-run >/dev/null 2>&1; rc=$?
[[ $rc == 2 ]] && pass "non-numeric --ram -> exit 2" || fail "non-numeric --ram rc=$rc"
$TOOL --iso "$T/fake.iso" --disk-size 4 --dry-run >/dev/null 2>&1; rc=$?
[[ $rc == 2 ]] && pass "too small --disk-size -> exit 2" || fail "small --disk-size rc=$rc"
$TOOL --iso "$T/fake.iso" --cpus >/dev/null 2>&1; rc=$?
[[ $rc == 2 ]] && pass "option without value -> exit 2" || fail "missing value rc=$rc"

# ---- dry run
out=$($TOOL --iso "$T/fake.iso" --dry-run --work-dir "$T/w1" --json-report "$T/r1.json" 2>&1); rc=$?
if [[ $rc == 0 ]]; then pass "--dry-run on a valid ISO exits 0"; else fail "--dry-run rc=$rc: $(tail -3 <<<"$out")"; fi
check "dry run reads the ISO volume label" 'grep -q "ISO volume label: GRAPHITE_TEST" <<<"$out"'
check "dry run extracts kernel + initramfs from the ISO (built-in ISO 9660 reader)" '[ -s "$T/w1/kernel/vmlinuz-linux" ] && [ -s "$T/w1/kernel/initramfs-linux.img" ]'
check "dry run creates no virtual disk" '[ ! -e "$T/w1/disk.qcow2" ]'
check "dry run starts no QEMU" '! pgrep -f "qemu-system-x86_64.*$T/w1" >/dev/null'
check "dry run prints the planned phases" 'grep -q "phase 1:" <<<"$out" && grep -q "phase 2:" <<<"$out" && grep -q "phase 3:" <<<"$out"'
check "dry run default disk 24G, RAM 4096, 4 CPUs" 'grep -q " 24 G (sparse)" <<<"$out" && grep -q -- "-m 4096 -smp 4" <<<"$out"'
check "dry run default install method image" 'grep -q "autoinstall (method" <<<"$out" || grep -q "graphite-iso-install --disk" <<<"$out"'
check "dry run reports DRY-RUN result" 'grep -q "^RESULT: DRY-RUN" <<<"$out"'
for p in 1 2 3; do
  check "generated phase $p guest payload exists" '[ -s "$T/w1/www/phase$p.sh" ]'
  check "generated phase $p guest payload passes bash -n" 'bash -n "$T/w1/www/phase$p.sh"'
done
$TOOL --iso "$T/fake.iso" --dry-run --work-dir "$T/w2" --install-method network --disk-size 30G --ram 2048 --cpus 2 --timeout 600 >/dev/null 2>&1; rc=$?
[[ $rc == 0 ]] && pass "--dry-run accepts --install-method network and custom sizes" || fail "custom options dry run rc=$rc"
check "network method generates --network-install in phase 1" 'grep -q -- "--network-install" "$T/w2/www/phase1.sh"'
check "image method does not force --network-install" '! grep -q "MARGS+=(--network-install)" "$T/w1/www/phase1.sh" || grep -q "METHOD" "$T/w1/www/phase1.sh"'
check "phase 1 honours METHOD=network only when asked" 'grep -q "^METHOD=network" "$T/w2/www/phase1.sh" && grep -q "^METHOD=image" "$T/w1/www/phase1.sh"'
for p in 1 2 3; do check "network-method phase $p payload passes bash -n" 'bash -n "$T/w2/www/phase$p.sh"'; done
$TOOL --iso "$T/fake.iso" --dry-run --work-dir "$T/w3" --disk-size 30G --ram 2048 --cpus 2 > "$T/w3.out" 2>&1
check "custom disk/RAM/CPU values appear in the plan" 'grep -q " 30 G (sparse)" "$T/w3.out" && grep -q -- "-m 2048 -smp 2" "$T/w3.out"'

# missing host tool -> dry run fails (PATH without qemu-img)
mkdir -p "$T/bin"
for b in bash python3 readlink dirname mktemp date grep sed tr dd cp mkdir rm cat tee sleep awk tail head; do
  src=$(command -v "$b") && ln -sf "$src" "$T/bin/$b"
done
out=$(PATH="$T/bin" $TOOL --iso "$T/fake.iso" --dry-run --work-dir "$T/w4" 2>&1); rc=$?
[[ $rc != 0 ]] && grep -q 'missing host tools' <<<"$out" && pass "dry run fails when qemu-system-x86_64/qemu-img are missing" || fail "missing tools rc=$rc"

# not an ISO
echo "not an iso" > "$T/junk.iso"
$TOOL --iso "$T/junk.iso" --dry-run --work-dir "$T/w5" >/dev/null 2>&1; rc=$?
[[ $rc != 0 ]] && pass "dry run fails on a file that is not an ISO 9660 image" || fail "junk iso rc=$rc"

# ---- JSON report schema
check "JSON report written" '[ -s "$T/r1.json" ]'
schema_ok='import json,sys
d=json.load(open(sys.argv[1]))
assert d["schema"]=="graphite-e2e-install-rollback/1"
for k in ("tool","iso","install_method","work_dir","dry_run","started","finished","result","phases"): assert k in d, k
assert d["result"] in ("PASS","FAIL","DRY-RUN")
assert d["install_method"] in ("image","network")
assert isinstance(d["dry_run"], bool)
assert [p["id"] for p in d["phases"]]==[1,2,3]
assert [p["name"] for p in d["phases"]]==["autoinstall","first-boot-verification","snapshot-rollback"]
for p in d["phases"]:
    assert p["status"] in ("PASS","FAIL","SKIPPED","NOT RUN","DRY-RUN"), p
    assert isinstance(p["checks"], list) and isinstance(p["detail"], str) and isinstance(p["log"], str)
    for c in p["checks"]: assert c["status"] in ("PASS","FAIL") and isinstance(c["name"], str)
'
check "JSON report matches the documented schema" 'python3 -c "$schema_ok" "$T/r1.json"'
check "JSON report marks dry_run=true and result DRY-RUN" 'python3 -c "import json; d=json.load(open(\"$T/r1.json\")); assert d[\"dry_run\"] is True and d[\"result\"]==\"DRY-RUN\""'
$TOOL --iso "$T/junk.iso" --dry-run --work-dir "$T/w6" --json-report "$T/r6.json" >/dev/null 2>&1
check "failed dry run still writes a valid JSON report with result FAIL" 'python3 -c "$schema_ok" "$T/r6.json" && python3 -c "import json; assert json.load(open(\"$T/r6.json\"))[\"result\"]==\"FAIL\""'

# report parser: feed synthetic serial logs (with CR characters like a real serial console)
mkdir -p "$T/syn/logs" "$T/syn/www" "$T/syn/kernel"
printf 'boot\r\nE2E-CHECK: PASS one\r\nE2E-CHECK: FAIL two\r\n' > "$T/syn/logs/phase2-boot.log"
# reuse the report writer by checking its python directly against synthetic logs
python3 - "$TOOL" <<'PY' > "$T/report-src.py"
import sys
s = open(sys.argv[1]).read()
a = s.index('    python3 - "$JSON_REPORT"'); b = s.index("PY\n", s.index("<<'PY'", a)) + 3
block = s[a:b].split("<<'PY'\n", 1)[1].rsplit("\nPY", 1)[0]
print(block)
PY
python3 "$T/report-src.py" "$T/syn.json" "$T/syn" x.iso image FAIL now PASS "" FAIL "" SKIPPED "" 0 >/dev/null 2>&1
check "report parser collects PASS/FAIL checks from serial logs (CR stripped)" 'python3 -c "import json; c=json.load(open(\"$T/syn.json\"))[\"phases\"][1][\"checks\"]; assert c==[{\"status\":\"PASS\",\"name\":\"one\"},{\"status\":\"FAIL\",\"name\":\"two\"}], c"'

# ---- guest payloads use the real GraphiteOS interfaces
P1=$T/w1/www/phase1.sh; P2=$T/w1/www/phase2.sh; P3=$T/w1/www/phase3.sh
check "phase 1 runs graphite-iso-install non-interactively (--yes)" 'grep -q "graphite-iso-install" "$P1" && grep -q -- "--yes" "$P1"'
check "phase 1 uses --serial-console (LUKS prompt + serial getty on ttyS0)" 'grep -q -- "--serial-console" "$P1"'
check "phase 1 passes secrets via --password-file/--luks-pass-file (not argv)" 'grep -q -- "--password-file" "$P1" && grep -q -- "--luks-pass-file" "$P1" && ! grep -q -- "--password \|--luks-pass " "$P1"'
check "phase 1 checks the installer exit code" 'grep -q "exit code 0" "$P1"'
check "phase 1 checks GRAPHITE-INSTALL: OK" 'grep -q "GRAPHITE-INSTALL: OK" "$P1"'
check "phase 1 powers off" 'grep -q "systemctl poweroff" "$P1"'
check "phase 2 calls graphite boot-status" 'grep -q "graphite boot-status" "$P2"'
check "phase 2 calls graphite diagnose --json" 'grep -q "graphite diagnose --json" "$P2"'
for probe in displays power updates; do
  check "phase 2 probes graphite-settings-backend $probe" 'grep -q "graphite-settings-backend \$probe" "$P2" || grep -q "for probe in .*\b'"$probe"'\b" "$P2"'
done
check "phase 2 runs snapper list" 'grep -q "snapper -c root list" "$P2"'
check "phase 2 checks /etc/grub.d/41_snapshots-btrfs and grub.cfg" 'grep -q "/etc/grub.d/41_snapshots-btrfs" "$P2" && grep -q "/boot/grub/grub.cfg" "$P2"'
check "phase 3 creates a labelled Snapper snapshot" 'grep -q "snapper -c root create" "$P3" && grep -q "graphite-e2e pre-snapshot" "$P3"'
check "phase 3 uses the canary /var/lib/graphite-e2e-canary" 'grep -q "CANARY=/var/lib/graphite-e2e-canary" "$P3"'
check "phase 3 simulates breakage (canary -> broken)" 'grep -q "broken" "$P3"'
check "phase 3 runs graphite rollback" 'grep -q "graphite rollback" "$P3"'
check "phase 3 reboots and verifies the restored canary" 'grep -q "systemctl reboot" "$P3" && grep -q "canary restored to good" "$P3"'
check "phase 3 powers off at the end" 'grep -q "systemctl poweroff" "$P3"'
check "host boots phase 1 with graphite.autorun" 'grep -q "graphite.autorun=\$HOST/phase1.sh" "$TOOL"'
check "host boots phases 2/3 from the disk without the ISO" 'grep -q "run_qemu \"\$WORK/logs/phase2-boot.log\" \"\$TIMEOUT_BOOT\" installed phase2.sh || true" "$TOOL" && ! grep -q "phase2.sh.*-cdrom" "$TOOL"'
check "host uses headless UEFI (OVMF pflash, -display none)" 'grep -q "if=pflash" "$TOOL" && grep -q -- "-display none" "$TOOL"'

# ---- referenced commands exist in the repo
check "repo has graphite/bin/graphite-iso-install" '[ -f graphite/bin/graphite-iso-install ]'
for flag in --disk --user --password-file --luks-pass-file --hostname --timezone --profile --serial-console --yes --network-install; do
  check "graphite-iso-install accepts $flag" 'grep -Eq "^[[:space:]]*$flag\)" graphite/bin/graphite-iso-install'
done
check "graphite-iso-install prints GRAPHITE-INSTALL: OK" 'grep -q "GRAPHITE-INSTALL: OK" graphite/bin/graphite-iso-install'
check "graphite-iso-install --serial-console adds console=ttyS0" 'grep -q "console=ttyS0" graphite/bin/graphite-iso-install'
check "graphite CLI has 'boot-status'" 'grep -Eq "^[[:space:]]*boot-status\)" graphite/bin/graphite'
check "graphite boot-status prints 'health now:'" 'grep -q "health now:" graphite/bin/graphite-boot-check'
check "graphite boot-status prints 'installed root'" 'grep -q "installed root" graphite/bin/graphite-boot-check'
check "graphite CLI has 'diagnose' (graphite-agent diagnose)" 'grep -Eq "^[[:space:]]*diagnose\)" graphite/bin/graphite'
check "graphite-agent diagnose supports --json" 'grep -q "graphite-agent diagnose \[--json\]" graphite/agent/graphite-agent'
check "diagnose JSON has ok/severity/healthy/checks" 'grep -q "\"ok\": True, \"severity\": sev, \"healthy\"" graphite/agent/graphite-agent'
check "repo has graphite/bin/graphite-settings-backend" '[ -f graphite/bin/graphite-settings-backend ]'
for probe in displays power updates; do
  check "graphite-settings-backend has '$probe'" 'grep -Eq "^[[:space:]]*\b'"$probe"'\)" graphite/bin/graphite-settings-backend'
done
check "graphite CLI has 'rollback N'" 'grep -Eq "^[[:space:]]*rollback\)" graphite/bin/graphite'
check "graphite rollback prints 'Rolled back: @ is now a copy of snapshot'" 'grep -q "Rolled back: @ is now a copy of snapshot" graphite/bin/graphite'
check "graphite rollback keeps the old root as @.before-rollback-*" 'grep -q "@.before-rollback-" graphite/bin/graphite'
check "graphite-config depends on snapper + grub-btrfs" 'grep -q "snapper" graphite/pkgs/graphite-config/PKGBUILD && grep -q "grub-btrfs" graphite/pkgs/graphite-config/PKGBUILD'
check "live ISO has graphite-autorun (graphite.autorun= kernel parameter)" 'grep -rq "ConditionKernelCommandLine=graphite.autorun" airootfs/etc/systemd/system/graphite-autorun.service'

# guest JSON assertions really work (catch quoting mistakes in the generated payloads)
dj='{"ok": true, "severity": "ok", "healthy": true, "checks": []}'
line=$(grep -F 'graphite diagnose --json has ok' "$P2")
if eval "$(sed -n "s/^chk \"[^\"]*\" '\(.*\)'$/\1/p" <<<"$line")"; then pass "phase 2 diagnose JSON assertion accepts a valid report"; else fail "phase 2 diagnose JSON assertion rejects a valid report"; fi
dj='nope'
if eval "$(sed -n "s/^chk \"[^\"]*\" '\(.*\)'$/\1/p" <<<"$line")"; then fail "phase 2 diagnose JSON assertion accepts garbage"; else pass "phase 2 diagnose JSON assertion rejects garbage"; fi

# ---- phase 3 snapshot-number capture (live QEMU run: "FAIL labelled Snapper pre-snapshot created (rc=0, #?)")
# snapper create prints the new number only with --print-number/-p; without it stdout is empty.
check "phase 3 asks snapper to print the snapshot number (--print-number/-p)" 'grep -Eq "snapper -c root create (--print-number|-p) " "$P3"'
check "phase 3 reads the snapshot number through snap_number" 'grep -q "| snap_number)" "$P3"'
check "phase 3 logs snapper stdout/stderr when the snapshot number is missing" 'grep -q "snapper create stdout:" "$P3" && grep -q "snapper create stderr" "$P3"'
check "phase 3b reads the saved snapshot number through snap_number" 'grep -q "snap_number < \"\$STATE\"" "$P3"'
FN=$T/snap_number.sh
sed -n '/^snap_number() {/,/^}/p' "$P3" > "$FN"
check "generated phase 3 defines snap_number" '[ -s "$FN" ]'
sn() { printf '%b' "$1" | bash -c "source '$FN'; snap_number"; }
snap_case() { # desc, input (printf %b), expected
  local got; got=$(sn "$2")
  if [[ $got == "$3" ]]; then pass "snap_number: $1 -> '${3:-<empty>}'"; else fail "snap_number: $1 -> got '$got', want '$3'"; fi
}
snap_case "plain number (snapper --print-number)" '7\n' 7
snap_case "no trailing newline" '7' 7
snap_case "CRLF line ending" '7\r\n' 7
snap_case "surrounding blanks" '  12 \n' 12
snap_case "leading blank line" '\n5\n' 5
snap_case "trailing blank lines" '5\n\n\n' 5
snap_case "notice line before the number" 'Creating snapshot...\n9\n' 9
snap_case "the empty stdout of create without --print-number" '' ''
snap_case "non-numeric output only" 'IO error.\n' ''

# ---- phase 3a/3b marker must survive the rollback (live QEMU run: after the rollback reboot the
# guest printed "phase 3a" again, so phase 3 ended "FAIL (0 failed, 26 passed)" without 3b).
# /var/lib is on @, which graphite rollback replaces with a copy of the pre-snapshot; /.snapshots
# is the separate @snapshots subvolume.
check "phase 3 marker is not stored on the rolled-back root (/var/lib)" '! grep -q "^STATE=/var/lib/" "$P3"'
check "phase 3 marker lives on /.snapshots (@snapshots, untouched by rollback)" 'grep -qx "STATE_DIR=/.snapshots" "$P3" && grep -qx '\''STATE=$STATE_DIR/graphite-e2e-state'\'' "$P3"'
check "phase 3a only writes the marker when /.snapshots is a mountpoint" 'grep -q '\''mountpoint -q "$STATE_DIR" && printf'\'' "$P3"'
check "phase 3a reports a failed marker check when the marker cannot be saved" 'grep -q "E2E-CHECK: FAIL phase marker saved outside the rolled-back root" "$P3"'
check "installer keeps /.snapshots on its own subvolume @snapshots" 'grep -q "subvol=@snapshots" graphite/bin/graphite-iso-install'
check "graphite rollback only renames/replaces the @ subvolume" 'grep -q '\''mv "$top/@" "$top/@.before-rollback-'\'' graphite/bin/graphite && ! grep -Eq "(mv|btrfs subvolume (delete|snapshot)).*@snapshots" graphite/bin/graphite'
# behavioural simulation: model @ as a directory that rollback restores from a snapshot copy
SIM=$T/sim; mkdir -p "$SIM/@/var/lib" "$SIM/@snapshots"
printf 'good\n' > "$SIM/@/var/lib/graphite-e2e-canary"
cp -a "$SIM/@" "$SIM/presnap"                       # snapper pre-snapshot of @
printf '1\n' > "$SIM/@/var/lib/graphite-e2e-state"   # old harness: marker on @ after the snapshot
printf '1\n' > "$SIM/@snapshots/graphite-e2e-state"  # new harness: marker on @snapshots
mv "$SIM/@" "$SIM/@.before-rollback-sim" && cp -a "$SIM/presnap" "$SIM/@"   # graphite rollback
check "simulation: old marker on /var/lib is lost after rollback (bug reproduced)" '[ ! -f "$SIM/@/var/lib/graphite-e2e-state" ]'
check "simulation: marker on /.snapshots survives rollback (phase 3b runs)" '[ "$(cat "$SIM/@snapshots/graphite-e2e-state" 2>/dev/null)" = 1 ]'

echo "e2e-install-rollback-check ok=$ok fails=$fails"
exit $((fails > 0))
