#!/usr/bin/env bash
# Audit hardening checks: disk-size preflight before wipe, partition target rejection,
# CLI hostname validation, DISK_MODIFIED error trap wording, secret CLI flag rejection,
# graphite logs bundle + secret exclusion, graphite-installer dead-PID + secret cleanup,
# rollback writability checks, and CI/doc hygiene.
set -euo pipefail
cd "$(dirname "$0")/.." || exit 1
ok=0 fails=0
pass() { echo "ok   $1"; ok=$((ok + 1)); }
fail() { echo "FAIL $1"; fails=$((fails + 1)); }

I=graphite/bin/graphite-iso-install
G=graphite/bin/graphite-installer
CLI=graphite/bin/graphite
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"

# 1. Disk-size check before wipe (B1)
fns_size=$(sed -n '/^die() {/,/^}/p; /^required_disk_bytes() {/,/^}/p; /^check_disk_size() {/,/^}/p' "$I")
mkdir -p "$T/img"
printf 'unpacked_bytes=10737418240\n' > "$T/img/image-info.txt"
req=$(METHOD=image IMAGE_DIR=$T/img bash -c "$fns_size; required_disk_bytes")
[[ $req == 13958643712 ]] && pass "required_disk_bytes: unpacked_bytes (10 GiB) + 3 GiB = 13 GiB" || fail "required_disk_bytes img: $req"
req_net=$(METHOD=network IMAGE_DIR=$T/img bash -c "$fns_size; required_disk_bytes")
[[ $req_net == 17179869184 ]] && pass "required_disk_bytes: network install falls back to 16 GiB" || fail "required_disk_bytes net: $req_net"
req_noinfo=$(METHOD=image IMAGE_DIR=$T/empty bash -c "$fns_size; required_disk_bytes")
[[ $req_noinfo == 17179869184 ]] && pass "required_disk_bytes: missing image-info.txt falls back to 16 GiB" || fail "required_disk_bytes noinfo: $req_noinfo"

cat > "$T/bin/blockdev" <<'S'
#!/bin/sh
case "$2" in
  /dev/small) echo 8589934592 ;;
  /dev/big)   echo 21474836480 ;;
esac
S
chmod +x "$T/bin/blockdev"
out=$(PATH=$T/bin:$PATH METHOD=image IMAGE_DIR=$T/img bash -c "$fns_size; check_disk_size /dev/small" 2>&1) && rc=0 || rc=$?
[[ $rc -ne 0 && $out == *"too small"* && $out == *"nothing was changed"* ]] && pass "check_disk_size rejects undersized disk before wipe" || fail "check_disk_size small: rc=$rc $out"
PATH=$T/bin:$PATH METHOD=image IMAGE_DIR=$T/img bash -c "$fns_size; check_disk_size /dev/big" && pass "check_disk_size accepts adequately sized disk" || fail "check_disk_size big"
awk '/^check_disk_size "\$DISK"/{s=NR} /^disk_summary "\$DISK"/{d=NR} /wipefs -af/{if(!w)w=NR} END{exit !(s && d && w && s < d && s < w)}' "$I" && pass "check_disk_size runs before confirmation and before wipefs" || fail "check_disk_size ordering"

# 2. Partition target rejection (B12)
fns_part=$(sed -n '/^die() {/,/^}/p; /^check_disk_target() {/,/^}/p' "$I")
cat > "$T/bin/lsblk" <<'S'
#!/bin/sh
case "$*" in
  *"/dev/sda2") echo part ;;
  *"/dev/sda")  echo disk ;;
  *"/dev/loop0") echo loop ;;
esac
S
chmod +x "$T/bin/lsblk"
out=$(PATH=$T/bin:$PATH bash -c "$fns_part; check_disk_target /dev/sda2" 2>&1) && rc=0 || rc=$?
[[ $rc -ne 0 && $out == *"is a partition"* ]] && pass "check_disk_target rejects partition /dev/sda2" || fail "part reject: rc=$rc $out"
PATH=$T/bin:$PATH bash -c "$fns_part; check_disk_target /dev/sda" && pass "check_disk_target accepts whole disk" || fail "disk accept"
PATH=$T/bin:$PATH bash -c "$fns_part; check_disk_target /dev/loop0" && pass "check_disk_target accepts loop device" || fail "loop accept"

# 3. CLI hostname validation (B11)
fns_host=$(sed -n '/^die() {/,/^}/p; /^validate_hostname() {/,/^}/p' "$I")
bash -c "$fns_host; validate_hostname graphite && validate_hostname my-pc-01" && pass "validate_hostname accepts valid hostnames" || fail "valid hostname rejected"
for badh in "-bad" "bad host" "bad.name" "$(printf 'a%.0s' {1..64})"; do
  if bash -c "$fns_host; validate_hostname \"\$1\"" _ "$badh" >/dev/null 2>&1; then
    fail "validate_hostname accepted invalid '$badh'"
  fi
done
pass "validate_hostname rejects invalid hostnames"

# 4. DISK_MODIFIED error trap wording (B13)
fns_exit=$(sed -n '/^on_exit() {/,/^}/p' "$I")
out0=$(bash -c "$fns_exit; release_disk() { :; }; STEP=3; DISK=/dev/vda; INSTALL_LOG=/tmp/x.log; DISK_MODIFIED=0; (exit 1); on_exit" 2>&1 || true)
[[ $out0 == *"was not modified"* ]] && pass "on_exit says disk was not modified when DISK_MODIFIED=0" || fail "on_exit 0: $out0"
out1=$(bash -c "$fns_exit; release_disk() { :; }; STEP=5; DISK=/dev/vda; INSTALL_LOG=/tmp/x.log; DISK_MODIFIED=1; (exit 1); on_exit" 2>&1 || true)
[[ $out1 == *"was already modified"* && $out1 == *"graphite logs"* ]] && pass "on_exit warns disk was already modified when DISK_MODIFIED=1" || fail "on_exit 1: $out1"

# 5. Reject --password and --luks-pass CLI flags (B5)
out_pw=$(bash "$I" --password secret 2>&1) && rc=0 || rc=$?
[[ $rc -ne 0 && $out_pw == *"--password-file"* ]] && pass "--password flag rejected pointing to --password-file" || fail "--password: rc=$rc $out_pw"
out_lk=$(bash "$I" --luks-pass secret 2>&1) && rc=0 || rc=$?
[[ $rc -ne 0 && $out_lk == *"--luks-pass-file"* ]] && pass "--luks-pass flag rejected pointing to --luks-pass-file" || fail "--luks-pass: rc=$rc $out_lk"

# 6. graphite logs diagnostic bundle & secret exclusion
help_out=$(GRAPHITE_PATH=$PWD/graphite bash "$CLI" --help)
[[ $help_out == *"logs [PATH]"* ]] && pass "graphite --help lists logs" || fail "help missing logs"
printf '==> [1/12] ok\npassword=SUPERSECRET\nluks=TOPSECRET\n' > "$T/fake-install.log"
mkdir -p "$T/logs-dir"
bundle=$(GRAPHITE_PATH=$PWD/graphite GRAPHITE_INSTALL_LOG=$T/fake-install.log bash "$CLI" logs "$T/logs-dir")
[[ -f $bundle && $bundle == "$T/logs-dir/graphite-logs-"*.tar.gz ]] && pass "graphite logs writes tarball into target directory" || fail "bundle path: $bundle"
[[ $(stat -c %a "$bundle") == 600 ]] && pass "graphite logs tarball mode is 0600" || fail "bundle mode: $(stat -c %a "$bundle")"
tar_list=$(tar -tzf "$bundle")
[[ $tar_list == *"system.txt"* && $tar_list == *"hardware.txt"* && $tar_list == *"install-log.txt"* ]] && pass "graphite logs tarball includes system, hardware, and install logs" || fail "tar list: $tar_list"
mkdir -p "$T/unpacked"; tar -xzf "$bundle" -C "$T/unpacked"
if grep -rqE 'SUPERSECRET|TOPSECRET' "$T/unpacked"; then
  fail "graphite logs leaked secret lines"
else
  pass "graphite logs excludes password/luks secret lines"
fi

# 7. graphite-installer set -euo pipefail, dead-PID busy()/status, and clear_secrets (B3, B4)
grep -q '^set -euo pipefail' "$G" && pass "graphite-installer uses set -euo pipefail" || fail "missing set -euo pipefail"
GD=$T/gi; mkdir -p "$GD"
printf 'disk=/dev/nope\nuser=Root\npassword=SECRET1\nluks=SECRET2\n' | GRAPHITE_INSTALLER_DIR=$GD bash "$G" answers >/dev/null 2>&1 || true
if grep -qE 'SECRET1|SECRET2' "$GD/answers" 2>/dev/null; then
  fail "failed answers left plaintext secrets in answers file"
else
  pass "failed answers clears plaintext secrets"
fi
printf 'disk=/dev/sda\nuser=tester\npassword=SECRET3\nluks=12345678\n' > "$GD/answers"
printf 'SECRET3' > "$GD/pw"; printf '12345678' > "$GD/luks"
GRAPHITE_INSTALLER_DIR=$GD bash "$G" clear-secrets
if grep -qE 'SECRET3|12345678' "$GD/answers" 2>/dev/null || [[ -e $GD/pw || -e $GD/luks ]]; then
  fail "clear-secrets left secrets behind"
else
  pass "clear-secrets scrubs answers and removes pw/luks files"
fi
echo "999999" > "$GD/pid"
echo "==> [4/12] Base system" > "$GD/install.log"
st_dead=$(GRAPHITE_INSTALLER_DIR=$GD bash "$G" status | sed -n "1p")
[[ $st_dead == state=failed ]] && pass "graphite-installer status reports state=failed for dead background PID" || fail "dead PID status: $st_dead"
sleep 30 &
spid=$!; trap 'kill "$spid" 2>/dev/null || true; rm -rf "$T"' EXIT
echo "$spid" > "$GD/pid"
st_live=$(GRAPHITE_INSTALLER_DIR=$GD bash "$G" status | sed -n "1p")
[[ $st_live == state=running ]] && pass "graphite-installer status reports state=running for live PID" || fail "live PID status: $st_live"
kill "$spid" 2>/dev/null || true

# 8. Rollback writable root (B2)
grep -q 'btrfs property set -ts "$top/@" ro false' "$CLI" && pass "graphite rollback ensures rolled-back @ is writable (ro=false)" || fail "rollback missing ro=false"
grep -q 'btrfs property get / ro' tests/selftest.sh && grep -q 'graphite-rollback-write-test' tests/selftest.sh && pass "selftest.sh verifies ro=false and real root write after rollback" || fail "selftest missing rollback write test"

# 9. CI/URL/template hygiene (B6..B10)
if grep -rn 'github\.com/Skeleten80/GraphiteOS' profiledef.sh airootfs/etc/os-release graphite/system/graphite-release graphite/pkgs/*/PKGBUILD 2>/dev/null; then
  fail "stale Skeleten80 URL remains"
else
  pass "all Skeleten80 repo URLs updated to nessalkindustries/GraphiteOS"
fi
bsnap=$(sed -n 's/^GRAPHITE_SNAPSHOT=${GRAPHITE_SNAPSHOT-\([^}]*\)}/\1/p' build.sh)
wsnap=$(sed -n 's/^[[:space:]]*default: "\([0-9/]*\)"/\1/p' .github/workflows/build-iso.yml | head -1)
[[ -n $bsnap && $bsnap == "$wsnap" ]] && pass "CI workflow snapshot ($wsnap) matches build.sh ($bsnap)" || fail "snapshot mismatch: build.sh=$bsnap wf=$wsnap"
bimg=$(sed -n 's/^GRAPHITE_IMAGE=${GRAPHITE_IMAGE:-\([^}]*\)}/\1/p' build.sh)
rimg=$(sed -n 's/^GRAPHITE_IMAGE=${GRAPHITE_IMAGE:-\([^}]*\)}/\1/p' tools/build-repo.sh)
[[ -n $bimg && $bimg == "$rimg" ]] && pass "tools/build-repo.sh container digest matches build.sh" || fail "digest mismatch: build.sh=$bimg build-repo=$rimg"
[[ -f .github/ISSUE_TEMPLATE/bug-report.yml ]] && grep -q 'graphite logs' .github/ISSUE_TEMPLATE/bug-report.yml && pass "bug-report.yml template exists and references graphite logs" || fail "bug-report.yml missing"

echo "audit-hardening-check ok=$ok fails=$fails"
exit $((fails > 0))
