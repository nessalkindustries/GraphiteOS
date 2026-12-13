#!/bin/bash
# graphite-iso-install post-install verification + saved install log (milestone 3, installer):
# verify_install against fake target trees (good, and each broken part), and the wiring (tee to a
# 0600 log, verify before Finishing, log copied to /var/log/graphite-install.log). No root, no disk.
set -u
cd "$(dirname "$0")/.." || exit 1
ok=0 fails=0; pass() { echo "ok   $1"; ok=$((ok+1)); }; fail() { echo "FAIL $1"; fails=$((fails+1)); }
I=graphite/bin/graphite-iso-install
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fn=$(sed -n '/^verify_install() {/,/^}/p' "$I")
[[ -n $fn ]] && pass "verify_install exists" || { fail "no verify_install"; echo "installer-verify-check ok=$ok fails=$fails"; exit 1; }
mkdir -p "$T/bin"; printf '#!/bin/sh\n[ "$1" = -U ] && grep -qx "$2" "%s/uuids"\n' "$T" > "$T/bin/blkid"; chmod +x "$T/bin/blkid"
printf 'aaaa-1111\nbbbb-2222\n' > "$T/uuids"
mk() { local r=$T/$1; rm -rf "$r"; mkdir -p "$r/boot/grub" "$r/boot/EFI/BOOT" "$r/etc" "$r/home/al"
  printf 'menuentry "Graphite" {\n\tlinux\t/vmlinuz-linux-zen root=x\n}\n' > "$r/boot/grub/grub.cfg"
  echo x > "$r/boot/EFI/BOOT/BOOTX64.EFI"; : > "$r/boot/vmlinuz-linux-zen"; : > "$r/boot/initramfs-linux-zen.img"
  printf '# x\nUUID=aaaa-1111 / btrfs rw 0 0\nUUID=bbbb-2222 /boot vfat rw 0 2\n' > "$r/etc/fstab"
  printf 'root:x:0:0::/root:/bin/bash\nal:x:1000:1000::/home/al:/bin/bash\n' > "$r/etc/passwd"
  mkdir -p "$r/etc/pacman.d/gnupg"; echo t > "$r/etc/pacman.d/gnupg/trustdb.gpg"
  printf '[core]\nInclude = x\n\n[graphite]\nSigLevel = Required\nServer = file:///var/lib/graphite/repo\n' > "$r/etc/pacman.conf"; echo "$r"; }
v() { PATH=$T/bin:$PATH bash -c 'log() { echo "$*"; }; '"$fn"'; verify_install "$@"' _ "$@" 2>&1; }
r=$(mk good); out=$(v "$r" al Required) && [[ $out == *"look right"* ]] && pass "a complete install passes" || fail "good: $out"
r=$(mk g1); : > "$r/boot/grub/grub.cfg"; out=$(v "$r" al Required); [[ $? != 0 && $out == *"no boot entry"* ]] && pass "empty GRUB menu fails" || fail "grub: $out"
r=$(mk g2); rm "$r/boot/EFI/BOOT/BOOTX64.EFI"; out=$(v "$r" al Required); [[ $? != 0 && $out == *BOOTX64* ]] && pass "missing UEFI loader fails" || fail "efi: $out"
r=$(mk g3); sed -i '/ \/boot /d' "$r/etc/fstab"; out=$(v "$r" al Required); [[ $? != 0 && $out == *"no /boot entry"* ]] && pass "fstab without /boot fails" || fail "fstab: $out"
r=$(mk g4); sed -i 's/aaaa-1111/dead-beef/' "$r/etc/fstab"; out=$(v "$r" al Required); [[ $? != 0 && $out == *"dead-beef"* ]] && pass "fstab UUID no device has fails" || fail "uuid: $out"
r=$(mk g5); out=$(v "$r" bob Required); [[ $? != 0 && $out == *"user bob does not exist"* ]] && pass "missing user fails" || fail "user: $out"
r=$(mk g6); sed -i 's/SigLevel = Required/SigLevel = Optional TrustAll/' "$r/etc/pacman.conf"; out=$(v "$r" al Required); [[ $? != 0 && $out == *"require signatures"* ]] && pass "signed build whose repo stopped requiring signatures fails" || fail "sig: $out"
r=$(mk g7); sed -i 's/SigLevel = Required/SigLevel = Optional TrustAll/' "$r/etc/pacman.conf"; out=$(v "$r" al "Optional TrustAll") && [[ $out == *unsigned* ]] && pass "unsigned dev build: allowed with a notice" || fail "dev: $out"
grep -q 'exec > >(tee -a "$INSTALL_LOG") 2>&1' "$I" && grep -q 'umask 077' "$I" && pass "install output is teed to a root-only log" || fail "no tee log"
awk '/^verify_install "\$MNT"/{v=NR} /^step "Finishing"/{f=NR} END{exit !(v && f && v < f)}' "$I" && pass "verification runs before Finishing (target still mounted)" || fail "verify not before Finishing"
grep -q 'install -Dm600 "$INSTALL_LOG" "$MNT/var/log/graphite-install.log"' "$I" && pass "log copied to /var/log/graphite-install.log (0600)" || fail "log not copied"
bash -n "$I" && pass "installer parses" || fail "syntax"
echo "installer-verify-check ok=$ok fails=$fails"; exit $((fails>0))
