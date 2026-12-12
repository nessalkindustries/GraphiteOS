#!/bin/bash
# Live ISO without baked-in random IDs (milestone 3, release/reproducible): the build hook removes
# brlapi.key, the iSCSI initiator name, NVMe hostid/hostnqn and ldconfig's aux-cache, runs before
# zzzz99 (which strips it from the image), and graphite-live-ids.service (enabled) recreates the IDs
# at boot. The service's script is run against a temp root by path substitution. No build needed.
set -u
cd "$(dirname "$0")/.." || exit 1
ok=0 fails=0; pass() { echo "ok   $1"; ok=$((ok+1)); }; fail() { echo "FAIL $1"; fails=$((fails+1)); }
H=airootfs/etc/pacman.d/hooks/zzzz50-graphite-drop-random-ids.hook
S=airootfs/etc/systemd/system/graphite-live-ids.service
[[ -f $H ]] && pass "build hook exists" || fail "no $H"
for f in /etc/brlapi.key /etc/iscsi/initiatorname.iscsi /etc/nvme/hostid /etc/nvme/hostnqn /var/cache/ldconfig/aux-cache; do
  grep -q "^Exec = .* $f" "$H" 2>/dev/null || grep -q "^Exec = .*$f" "$H" 2>/dev/null || fail "hook does not remove $f"
done; pass "hook removes all five files"
head -1 "$H" 2>/dev/null | grep -q 'remove from airootfs' && pass "hook is stripped from the image (zzzz99 marker)" || fail "no marker"
[[ $(printf '%s\n' "$(basename "$H")" zzzz99-remove-custom-hooks-from-airootfs.hook | sort | head -1) == "$(basename "$H")" ]] && pass "hook sorts before zzzz99" || fail "order"
[[ -L airootfs/etc/systemd/system/sysinit.target.wants/graphite-live-ids.service ]] && pass "graphite-live-ids.service enabled (sysinit.target.wants)" || fail "service not enabled"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cmd=$(sed -n "s/^ExecStart=\/usr\/bin\/bash -c '\(.*\)'$/\1/p" "$S" 2>/dev/null)
[[ -n $cmd ]] && pass "service has a bash ExecStart" || fail "no ExecStart"
mkdir -p "$T/bin"; printf '#!/bin/sh\necho iqn.2005-03.org.open-iscsi:test\n' > "$T/bin/iscsi-iname"; printf '#!/bin/sh\necho 0123456789abcdef0123456789abcdef\n' > "$T/bin/mcookie"; chmod +x "$T/bin"/*
run() { PATH=$T/bin:/usr/bin:/bin bash -c "$(sed "s#/etc/#$T/etc/#g" <<<"$cmd")"; }
run; [[ $(cat "$T/etc/iscsi/initiatorname.iscsi" 2>/dev/null) == "InitiatorName=iqn.2005-03.org.open-iscsi:test" && -s $T/etc/nvme/hostid && -s $T/etc/nvme/hostnqn && -s $T/etc/brlapi.key ]] && pass "boot service creates all four IDs" || fail "service output: $(ls -R "$T/etc" 2>&1 | tr '\n' ' ')"
[[ $(stat -c %a "$T/etc/brlapi.key" 2>/dev/null) == 640 ]] && pass "brlapi.key is not world-readable (0640)" || fail "brlapi.key mode $(stat -c %a "$T/etc/brlapi.key" 2>&1)"
id1=$(cat "$T/etc/nvme/hostid"); run; [[ $(cat "$T/etc/nvme/hostid") == "$id1" ]] && pass "existing IDs are kept (only missing files are created)" || fail "ID overwritten"
grep -q 'graphite-live-ids' docs/reproducible-builds.md && pass "documented" || fail "docs"
echo "live-ids-check ok=$ok fails=$fails"; exit $((fails>0))
