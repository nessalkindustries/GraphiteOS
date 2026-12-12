#!/bin/bash
# graphite-iso-install disk selection (milestone 3, installer): the confirmation names the disk
# (type /dev/X, not "yes"), shows size/model/partitions first, and the live boot drive is refused.
# Stubbed lsblk/findmnt; nothing is run against a real disk.
set -u
cd "$(dirname "$0")/.." || exit 1
ok=0 fails=0; pass() { echo "ok   $1"; ok=$((ok+1)); }; fail() { echo "FAIL $1"; fails=$((fails+1)); }
I=graphite/bin/graphite-iso-install
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fns=$(sed -n '/^disk_summary() {/,/^}/p; /^boot_media_disk() {/,/^}/p' "$I")
[[ $fns == *disk_summary* && $fns == *boot_media_disk* ]] && pass "disk_summary and boot_media_disk exist" || fail "functions missing"
mkdir -p "$T/bin"
cat > "$T/bin/lsblk" <<'S'
#!/bin/sh
case "$*" in
  "-dno SIZE,MODEL,TRAN /dev/sdb") echo " 476.9G Samsung SSD 860  sata" ;;
  "-lnpo NAME,SIZE,FSTYPE,LABEL /dev/sdb") printf '/dev/sdb 476.9G\n/dev/sdb1 100M vfat EFI\n/dev/sdb2 476.8G ntfs Windows\n' ;;
  "-lnpo NAME /dev/sdb") printf '/dev/sdb\n/dev/sdb1\n/dev/sdb2\n' ;;
  "-no PKNAME /dev/sdc1") echo sdc ;;
esac
S
printf '#!/bin/sh\n[ "$GRAPHITE_BOOTMNT" = "%s/live" ] && echo /dev/sdc1\n' "$T" > "$T/bin/findmnt"; chmod +x "$T/bin"/*
out=$(PATH=$T/bin:$PATH bash -c "$fns; disk_summary /dev/sdb")
[[ $out == *"Disk /dev/sdb: 476.9G Samsung SSD 860 sata"* && $out == *"/dev/sdb2  476.8G  ntfs Windows"* ]] && pass "summary names size, model and each partition (shows the Windows partition)" || fail "summary: $out"
out=$(PATH=$T/bin:$PATH GRAPHITE_BOOTMNT=$T/live bash -c "$fns; boot_media_disk")
[[ $out == /dev/sdc ]] && pass "finds the live boot drive" || fail "boot media: [$out]"
out=$(PATH=$T/bin:$PATH GRAPHITE_BOOTMNT=$T/none bash -c "$fns; boot_media_disk; echo rc=\$?")
[[ $out == rc=0 ]] && pass "no live boot mount: no boot drive, no error" || fail "no bootmnt: [$out]"
grep -q 'Type the disk name ($DISK) to continue' "$I" && grep -q '\[\[ $c == "$DISK" \]\] || die' "$I" && pass "confirmation requires typing the disk name" || fail "still a yes prompt"
! grep -q "Type 'yes' to continue" "$I" && pass "the old 'yes' confirmation is gone" || fail "yes prompt remains"
grep -q 'is the drive this live system booted from' "$I" && pass "installing onto the live boot drive is refused" || fail "no boot-drive guard"
awk '/^disk_summary "\$DISK"/{a=NR} /^if \(\(! YES\)\); then/{b=NR} /^cryptsetup|wipefs -af/{if(!c)c=NR} END{exit !(a && b && a < b && a < c)}' "$I" && pass "summary is shown before the prompt and before anything is wiped" || fail "order"
bash -n "$I" && pass "installer parses" || fail "syntax"
echo "installer-disk-check ok=$ok fails=$fails"; exit $((fails>0))
