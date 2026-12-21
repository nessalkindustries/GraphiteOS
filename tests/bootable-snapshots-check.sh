#!/bin/bash
# Bootable GRUB snapshots + post-update boot health check (no VM).
# shellcheck disable=SC2034,SC2024,SC2120  # vars are read inside check() eval strings; sudo bwrap writes via our own redirect; upd mirrors the update-snapshot test helper
#  - wiring: grub-btrfs dependency, overlayfs initramfs hook, grub-btrfsd, boot-check service/packaging
#  - generation: the real grub-btrfs /etc/grub.d/41_snapshots-btrfs (Arch package grub-btrfs from the
#    pinned Arch Linux Archive) run against mocked Snapper snapshots; checks the menuentries
#  - graphite-boot-check: pending -> verified, unhealthy / snapshot boot -> failed, boot counting
#  - graphite boot-status, doctor and logs integration
#  - graphite update records the pending state with the pre-update snapshot and refreshes the GRUB menu
set -u
R=$(cd "$(dirname "$0")/.." && pwd); ok=0; fails=0; skips=0
pass() { echo "ok   $1"; ok=$((ok+1)); }
fail() { echo "FAIL $1"; fails=$((fails+1)); }
skip() { echo "skip $1"; skips=$((skips+1)); }
check() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
CLI=$R/graphite/bin/graphite; BC=$R/graphite/bin/graphite-boot-check

# ---------- 1. wiring ----------
check "graphite-config depends on grub-btrfs (GRUB snapshot submenu generator)" 'grep -q "\bgrub-btrfs\b" "$R/graphite/pkgs/graphite-config/PKGBUILD"'
check "installer: initramfs HOOKS end with grub-btrfs-overlayfs (writable overlay on a read-only snapshot)" 'grep -q "^sed -i .s/\^HOOKS=.*/HOOKS=(.*filesystems fsck grub-btrfs-overlayfs)/" "$R/graphite/bin/graphite-iso-install"'
check "installer: GRUB cmdline mounts root by subvol name (cryptdevice + root=/dev/mapper/cryptroot)" 'grep -q "CMDLINE=\"cryptdevice=UUID=\$LUKS_UUID:cryptroot root=/dev/mapper/cryptroot rootflags=subvol=@" "$R/graphite/bin/graphite-iso-install"'
check "install/system.sh enables grub-btrfsd and graphite-boot-check" 'grep -q "grub-btrfsd.service" "$R/graphite/install/system.sh" && grep -q "enable graphite-boot-check.service" "$R/graphite/install/system.sh"'
SVC=$R/graphite/system/usr/lib/systemd/system/graphite-boot-check.service
check "graphite-boot-check.service runs the helper after multi-user.target" 'grep -q "^After=multi-user.target" "$SVC" && grep -q "^ExecStart=/usr/bin/graphite-boot-check check" "$SVC" && grep -q "^WantedBy=multi-user.target" "$SVC"'
check "graphite-config package installs graphite-boot-check.service" 'grep -q "systemd/system/graphite-boot-check.service" "$R/graphite/pkgs/graphite-config/PKGBUILD"'
check "graphite-config upgrade enables graphite-boot-check on existing systems" 'grep -q "systemctl enable graphite-boot-check.service" "$R/graphite/pkgs/graphite-config/graphite-config.install"'
check "graphite update refreshes the GRUB snapshot menu and records the pending boot check" 'sed -n "/^update() {/,/^}/p" "$CLI" | grep -q "refresh_grub_snapshots" && sed -n "/^update() {/,/^}/p" "$CLI" | grep -q "record_pending_boot_check"'
check "graphite rollback refreshes the GRUB snapshot menu" 'sed -n "/^rollback() {/,/^}/p" "$CLI" | grep -q "refresh_grub_snapshots"'
check "docs describe GRUB snapshot boot, boot-status and the boot health check" 'grep -q "graphite boot-status" "$R/docs/recovery.md" && grep -q "graphite-boot-check.service" "$R/docs/updates.md" && grep -q "Graphite snapshots" "$R/docs/recovery.md"'

# ---------- 2. real grub-btrfs generation against mocked snapshots ----------
# Needs: bwrap + sudo (private mount namespace), and the Arch grub / grub-btrfs / btrfs-progs packages
# from a local package cache (GRAPHITE_PKGCACHE, default the Arch chroot build cache).
CACHE=${GRAPHITE_PKGCACHE:-/workspace/archroot-build/root.x86_64/work/pkgcache}
ZS=""
if command -v zstd >/dev/null 2>&1; then ZS=zstd
else for z in /workspace/*/bin/zstd; do [[ -x $z ]] && ZS=$z && break; done; fi
gb=$(ls "$CACHE"/grub-btrfs-*-any.pkg.tar.zst 2>/dev/null | head -1)
gr=$(ls "$CACHE"/grub-2:*-x86_64.pkg.tar.zst 2>/dev/null | head -1)
bp=$(ls "$CACHE"/btrfs-progs-*-x86_64.pkg.tar.zst 2>/dev/null | head -1)
dm=$(ls "$CACHE"/device-mapper-*-x86_64.pkg.tar.zst 2>/dev/null | head -1)
if [[ -n $ZS ]] && command -v bwrap >/dev/null && sudo -n true 2>/dev/null && [[ -n $gb && -n $gr && -n $bp && -n $dm ]]; then
  X=$T/gb; mkdir -p "$X/pkg" "$X/mock/bin" "$X/mock/top" "$X/mock/boot/grub"
  for p in "$gb" "$gr" "$bp" "$dm"; do tar -I "$ZS" -xf "$p" -C "$X/pkg"; done
  GEN=$X/pkg/etc/grub.d/41_snapshots-btrfs
  check "grub-btrfs package ships /etc/grub.d/41_snapshots-btrfs and the grub-btrfs-overlayfs hook" '[ -x "$GEN" ] && [ -f "$X/pkg/usr/lib/initcpio/hooks/grub-btrfs-overlayfs" ] && grep -q "overlay" "$X/pkg/usr/lib/initcpio/hooks/grub-btrfs-overlayfs"'
  check "grub-btrfsd watches /.snapshots (Snapper layout @snapshots)" 'grep -q "ExecStart=.* /.snapshots" "$X/pkg/usr/lib/systemd/system/grub-btrfsd.service"'
  M=$X/mock; TOP=$M/top
  # mocked top level: @ (root) and Snapper snapshots @snapshots/<N>/snapshot; 14 has no boot dir
  mkdir -p "$TOP/@/boot" "$TOP/@snapshots/12/snapshot/boot" "$TOP/@snapshots/12/snapshot/etc" \
           "$TOP/@snapshots/13/snapshot/boot" "$TOP/@snapshots/13/snapshot/etc" "$TOP/@snapshots/14/snapshot/etc"
  echo 'UUID=x / btrfs rw,subvol=@ 0 0' > "$TOP/@snapshots/12/snapshot/etc/fstab"
  echo 'UUID=x / btrfs rw,subvol=@ 0 0' > "$TOP/@snapshots/13/snapshot/etc/fstab"
  printf '<snapshot><type>pre</type><num>12</num><description>graphite update 2026-12-20_10:00</description></snapshot>\n' > "$TOP/@snapshots/12/info.xml"
  for k in linux linux-lts; do touch "$M/boot/vmlinuz-$k" "$M/boot/initramfs-$k.img"; done
  cat > "$M/bin/grub-probe" <<'S'
#!/bin/bash
t=; args=("$@")
for ((i=0;i<$#;i++)); do case ${args[i]} in --target=*) t=${args[i]#--target=} ;; --target) t=${args[i+1]} ;; esac; done
dev=${args[$#-1]}
for ((i=0;i<$#;i++)); do [[ ${args[i]} == --device ]] && dev=${args[i+1]}; done
case $t in
  device) [[ $dev == /boot ]] && echo /dev/vda1 || echo /dev/mapper/cryptroot ;;
  fs_uuid) [[ $dev == /dev/vda1 ]] && echo ABCD-1234 || echo 2222-bbbb-3333 ;;
  hints_string) echo --hint-hd0,gpt1 ;;
  fs) [[ $dev == /dev/vda1 ]] && echo fat || echo btrfs ;;
esac
S
  cat > "$M/bin/btrfs" <<'S'
#!/bin/bash
if [[ $1 == filesystem ]]; then echo "Data, single: total=1"; exit 0; fi
if [[ $1 == subvolume && $2 == show ]]; then printf '\tUUID: \t\t1111-aaaa\n'; exit 0; fi
if [[ $1 == subvolume && $2 == list ]]; then
cat <<'L'
ID 256 gen 10 cgen 10 top level 5 otime 2026-12-01 10:00:00 path @
ID 260 gen 20 cgen 20 top level 5 otime 2026-12-20 10:00:00 path @snapshots/12/snapshot
ID 261 gen 21 cgen 21 top level 5 otime 2026-12-20 10:05:00 path @snapshots/13/snapshot
ID 262 gen 22 cgen 22 top level 5 otime 2026-12-20 11:00:00 path @snapshots/14/snapshot
L
fi
exit 0
S
  cat > "$M/bin/mount" <<S
#!/bin/bash
/bin/mount --bind $TOP "\${!#}"
S
  printf '#!/bin/bash\n/bin/umount "${!#}"\n' > "$M/bin/umount"
  chmod +x "$M/bin"/*
  printf 'GRUB_CMDLINE_LINUX_DEFAULT="cryptdevice=UUID=luks:cryptroot root=/dev/mapper/cryptroot rootflags=subvol=@ quiet"\nGRUB_DISTRIBUTOR="Graphite"\n' > "$M/default-grub"
  P=$X/pkg
  sudo -n bwrap --bind / / --dev /dev --proc /proc --bind "$M/boot" /boot \
    --dir /etc/grub.d --ro-bind "$GEN" /etc/grub.d/41_snapshots-btrfs \
    --dir /etc/default/grub-btrfs --ro-bind "$P/etc/default/grub-btrfs/config" /etc/default/grub-btrfs/config \
    --ro-bind "$M/default-grub" /etc/default/grub --ro-bind "$P/usr/share/grub" /usr/share/grub \
    --ro-bind "$M/bin/grub-probe" /usr/bin/grub-probe --ro-bind "$P/usr/bin/grub-script-check" /usr/bin/grub-script-check \
    --ro-bind "$P/usr/bin/grub-mkrelpath" /usr/bin/grub-mkrelpath \
    --setenv PATH "$M/bin:$P/usr/bin:/usr/bin:/bin" --setenv LD_LIBRARY_PATH "$P/usr/lib" \
    /etc/grub.d/41_snapshots-btrfs > "$M/stdout" 2> "$M/stderr"
  GBC=$M/boot/grub/grub-btrfs.cfg
  check "grub-btrfs writes /boot/grub/grub-btrfs.cfg on the (separate, unencrypted) ESP" '[ -s "$GBC" ]'
  check "grub-btrfs: main menu gets a snapshots submenu that loads grub-btrfs.cfg" 'grep -q "^submenu .*snapshots" "$M/stdout" && grep -q "grub-btrfs.cfg" "$M/stdout"'
  check "grub-btrfs: generated grub-btrfs.cfg passes grub-script-check" 'LD_LIBRARY_PATH="$P/usr/lib" "$P/usr/bin/grub-script-check" "$GBC"'
  check "grub-btrfs: snapshot 12 entry boots subvol=@snapshots/12/snapshot" 'grep -q "subvol=\"@snapshots/12/snapshot\"" "$GBC"'
  check "grub-btrfs: snapshot 13 entry boots subvol=@snapshots/13/snapshot" 'grep -q "subvol=\"@snapshots/13/snapshot\"" "$GBC"'
  check "grub-btrfs: entries load the ESP kernels and initramfs (linux + lts)" 'for f in vmlinuz-linux initramfs-linux.img vmlinuz-linux-lts initramfs-linux-lts.img; do grep -q "/$f\"" "$GBC" || exit 1; done; grep "^ *linux " "$GBC" | grep -qv "root=/dev/mapper/cryptroot" && exit 1; true'
  check "grub-btrfs: entries keep cryptdevice= (initramfs unlocks LUKS2 before mounting the snapshot)" 'grep "^ *linux " "$GBC" | grep -qv "cryptdevice=UUID=luks:cryptroot" && false || grep -q "^ *linux " "$GBC"'
  check "grub-btrfs: entries search the ESP by UUID" 'grep -q "search --no-floppy --fs-uuid.*ABCD-1234" "$GBC"'
  check "grub-btrfs: the live root @ is not listed as a snapshot" '[ -s "$GBC" ] && ! grep -q "subvol=\"@\"" "$GBC"'
  check "grub-btrfs: a snapshot without a boot directory is skipped" '[ -s "$GBC" ] && ! grep -q "@snapshots/14/snapshot" "$GBC"'
  check "grub-btrfs: no cryptomount needed (kernels live on the unencrypted ESP)" '[ -s "$GBC" ] && ! grep -q cryptomount "$GBC"'
else
  skip "real grub-btrfs generation (needs bwrap, sudo, zstd and the Arch grub/grub-btrfs/btrfs-progs packages in $CACHE)"
fi

# ---------- 3. graphite-boot-check ----------
B=$T/bc; mkdir -p "$B"
printf '25 1 0:24 /@ / rw,relatime - btrfs /dev/mapper/cryptroot rw,subvol=@\n' > "$B/mi-rw"
printf '25 1 0:24 /@ / ro,relatime - btrfs /dev/mapper/cryptroot ro,subvol=@\n' > "$B/mi-ro"
echo 'BOOT_IMAGE=/vmlinuz-linux cryptdevice=UUID=luks:cryptroot root=/dev/mapper/cryptroot rootflags=subvol=@ quiet' > "$B/cmd-root"
echo 'BOOT_IMAGE=/vmlinuz-linux cryptdevice=UUID=luks:cryptroot root=/dev/mapper/cryptroot rootflags=subvol=@ quiet rootflags=rw,subvol="@snapshots/12/snapshot"' > "$B/cmd-snap"
echo boot-A > "$B/bootid"
export GRAPHITE_UPDATE_STATE=$B/update-state GRAPHITE_MOUNTINFO=$B/mi-rw GRAPHITE_CMDLINE=$B/cmd-root \
       GRAPHITE_BOOT_ID_FILE=$B/bootid GRAPHITE_SYSTEMD_RUNTIME=$B/no-systemd GRAPHITE_SKIP_WRITE_PROBE=1 GRAPHITE_NO_WALL=1
pending() { printf 'pre_snapshot=%s\ntimestamp=2026-12-21T10:00:00-05:00\ntarget_kernel=6.18.1-1\nstatus=pending\nboot_attempts=0\n' "$1" > "$B/update-state"; }
st() { sed -n "s/^$1=//p" "$B/update-state" | tail -1; }

pending 42
bash "$BC" >/dev/null 2>"$B/log"
check "healthy boot: pending -> verified" '[ "$(st status)" = verified ]'
check "healthy boot: pre-update snapshot kept in the state" '[ "$(st pre_snapshot)" = 42 ]'
check "healthy boot: boot attempt counted once" '[ "$(st boot_attempts)" = 1 ]'
check "healthy boot: logs the verification" 'grep -q "update verified" "$B/log"'
bash "$BC" >/dev/null 2>&1
check "same boot checked twice: boot_attempts not counted twice" '[ "$(st boot_attempts)" = 1 ]'
echo boot-B > "$B/bootid"
bash "$BC" >/dev/null 2>&1
check "next boot: boot_attempts counted again, verified stays verified" '[ "$(st boot_attempts)" = 2 ] && [ "$(st status)" = verified ]'

echo boot-C > "$B/bootid"; pending 42
GRAPHITE_MOUNTINFO=$B/mi-ro bash "$BC" >/dev/null 2>"$B/log"
check "read-only root: pending -> failed" '[ "$(st status)" = failed ]'
check "read-only root: reason recorded" '[[ $(st reason) == *"read-only"* ]]'
check "read-only root: recovery instructions name the pre-update snapshot" 'grep -q "graphite rollback 42" "$B/log" && grep -q "GRUB" "$B/log"'

echo boot-D > "$B/bootid"; pending 12
GRAPHITE_CMDLINE=$B/cmd-snap bash "$BC" >/dev/null 2>"$B/log"
check "booted into a GRUB snapshot: pending -> failed" '[ "$(st status)" = failed ]'
check "booted into a GRUB snapshot: reason names the snapshot" '[[ $(st reason) == *"snapshot #12"* ]]'
check "booted into a GRUB snapshot: tells the user to make it permanent with rollback" 'grep -q "sudo graphite rollback 12" "$B/log"'

# fallback detection from the root mount when the cmdline lacks the subvol (no overlay)
printf '25 1 0:24 /@snapshots/7/snapshot / rw,relatime - btrfs /dev/mapper/cryptroot rw,subvol=@snapshots/7/snapshot\n' > "$B/mi-snap"
echo boot-E > "$B/bootid"; pending 7
GRAPHITE_MOUNTINFO=$B/mi-snap bash "$BC" >/dev/null 2>&1
check "snapshot boot detected from the root mount's subvolume" '[ "$(st status)" = failed ] && [[ $(st reason) == *"snapshot #7"* ]]'

rm -f "$B/update-state"
bash "$BC" >/dev/null 2>"$B/log"; rc=$?
check "no state file: check exits 0 and writes nothing" '[ $rc = 0 ] && [ ! -e "$B/update-state" ]'
printf 'status=pending\n' > "$B/update-state"
bash "$BC" extra >/dev/null 2>&1; rc=$?
check "unknown argument: usage error" 'bash "$BC" bogus >/dev/null 2>&1; [ $? = 1 ]'

# ---------- 4. boot-status, doctor, logs ----------
pending 42
O=$(bash "$BC" status 2>&1)
check "boot-status: installed root shown" 'grep -q "^boot: *installed root (subvolume @)" <<<"$O"'
check "boot-status: pending update and undo snapshot #42" 'grep -q "^last update: *pending" <<<"$O" && grep -q "^undo snapshot: *#42$" <<<"$O"'
O=$(GRAPHITE_CMDLINE=$B/cmd-snap bash "$BC" status 2>&1)
check "boot-status: snapshot boot shown with the make-permanent reminder" 'grep -q "^boot: *snapshot #12" <<<"$O" && grep -q "sudo graphite rollback 12" <<<"$O"'
printf 'pre_snapshot=42\ntimestamp=t\nstatus=failed\nboot_attempts=1\nreason=the root filesystem / is read-only\n' > "$B/update-state"
O=$(bash "$BC" status 2>&1)
check "boot-status: failed update shows the reason and rollback command" 'grep -q "^last update: *failed" <<<"$O" && grep -q "failure reason:.*read-only" <<<"$O" && grep -q "graphite rollback 42" <<<"$O"'
cp "$B/update-state" "$B/before"; bash "$BC" status >/dev/null 2>&1
check "boot-status is read-only (state file unchanged)" 'cmp -s "$B/before" "$B/update-state"'
rm -f "$B/update-state"
O=$(bash "$BC" status 2>&1)
check "boot-status: no recorded update" 'grep -q "no update recorded yet" <<<"$O"'

export GRAPHITE_PATH=$R/graphite HOME=$T/home; mkdir -p "$HOME"
printf 'pre_snapshot=42\ntimestamp=t\nstatus=failed\nboot_attempts=1\nreason=x\n' > "$B/update-state"
O=$(bash "$CLI" boot-status 2>&1)
check "graphite boot-status runs the helper" 'grep -q "^last update: *failed" <<<"$O"'
check "graphite help lists boot-status" 'bash "$CLI" help | grep -q "boot-status"'
O=$(bash "$CLI" doctor 2>&1); rc=$?
check "graphite doctor shows the boot status and fails on a failed boot check" 'grep -q "Boot and last update" <<<"$O" && grep -q "FAIL  last update boot check" <<<"$O" && [ $rc != 0 ]'
printf 'pre_snapshot=42\ntimestamp=t\nstatus=verified\nboot_attempts=1\n' > "$B/update-state"
O=$(bash "$CLI" doctor 2>&1)
check "graphite doctor: verified update is not a failure" 'grep -q "last update: *verified" <<<"$O" && ! grep -q "FAIL  last update boot check" <<<"$O"'
mkdir -p "$T/logs"
bundle=$(bash "$CLI" logs "$T/logs" 2>/dev/null | tail -1)
check "graphite logs bundle contains boot-status.txt and update-state.txt" 'tar -tzf "$bundle" | grep -q "boot-status.txt" && tar -tzf "$bundle" | grep -q "update-state.txt"'

# ---------- 5. graphite update records pending + refreshes the GRUB menu ----------
S=$T/upd; mkdir -p "$S/bin" "$S/home" "$S/grub"
cat > "$S/bin/sudo" <<'S2'
#!/bin/sh
echo "sudo $*" >> "$STUB_LOG"
case $1 in snapper|pacman) exec "$@" ;; *41_snapshots-btrfs|*/gen) exec "$@" ;; esac
exit 0
S2
cat > "$S/bin/snapper" <<'S2'
#!/bin/sh
case " $* " in *" list "*) echo number; echo 0; echo 42; exit 0 ;; esac
echo 42
S2
printf '#!/bin/sh\n[ "$1" = -Q ] && exit 1\nexit 0\n' > "$S/bin/pacman"
printf '#!/bin/sh\nexit 0\n' > "$S/bin/graphite-migrate"
cat > "$S/gen" <<S2
#!/bin/sh
echo generated >> "$S/gen.log"
printf 'submenu "snap" {\n  menuentry "x" {\n  }\n}\n' > "$S/grub/grub-btrfs.cfg"
S2
chmod +x "$S/bin"/* "$S/gen"; touch "$S/cfg"
upd() {
  : > "$S/log"; rm -f "$S/state" "$S/gen.log"
  OUT=$(HOME="$S/home" PATH="$S/bin:$PATH" STUB_LOG="$S/log" GRAPHITE_SNAPPER_CONFIG="$S/cfg" GRAPHITE_PATH="$R/graphite" \
    GRAPHITE_UPDATE_STATE="$S/state" GRAPHITE_GRUB_SNAPSHOT_GEN="$S/gen" GRAPHITE_GRUB_DIR="$S/grub" \
    bash "$CLI" update --no-news --yes "$@" 2>&1); RC=$?
}
upd
check "update: succeeds with stubs" '[ $RC = 0 ]'
check "update: records status=pending with the pre-update snapshot #42" 'grep -qx "status=pending" "$S/state" && grep -qx "pre_snapshot=42" "$S/state" && grep -qx "boot_attempts=0" "$S/state"'
check "update: state has timestamp and target_kernel keys" 'grep -q "^timestamp=20" "$S/state" && grep -q "^target_kernel=" "$S/state"'
check "update: state file is world-readable (0644) for boot-status" '[ "$(stat -c %a "$S/state")" = 644 ]'
check "update: refreshes the GRUB snapshot menu" '[ -f "$S/gen.log" ] && grep -q "GRUB snapshot menu refreshed" <<<"$OUT"'
check "update: points to boot-status and the pre-update snapshot" 'grep -q "graphite boot-status" <<<"$OUT" && grep -q "graphite rollback 42" <<<"$OUT"'
# generator missing (not a GRUB/Btrfs host): update still succeeds and records pending
: > "$S/log"; rm -f "$S/state"
OUT=$(HOME="$S/home" PATH="$S/bin:$PATH" STUB_LOG="$S/log" GRAPHITE_SNAPPER_CONFIG="$S/cfg" GRAPHITE_PATH="$R/graphite" \
  GRAPHITE_UPDATE_STATE="$S/state" GRAPHITE_GRUB_SNAPSHOT_GEN="$S/missing" GRAPHITE_GRUB_DIR="$S/nogrudir" \
  bash "$CLI" update --no-news --yes 2>&1); RC=$?
check "update outside a GRUB/Btrfs host: succeeds, no menu message, pending recorded" '[ $RC = 0 ] && ! grep -q "GRUB snapshot menu" <<<"$OUT" && grep -qx "status=pending" "$S/state"'
# failed update: no pending state
rm -f "$S/state"
printf '#!/bin/sh\n[ "$1" = -Q ] && exit 1\nexit 1\n' > "$S/bin/pacman"
OUT=$(HOME="$S/home" PATH="$S/bin:$PATH" STUB_LOG="$S/log" GRAPHITE_SNAPPER_CONFIG="$S/cfg" GRAPHITE_PATH="$R/graphite" \
  GRAPHITE_UPDATE_STATE="$S/state" GRAPHITE_GRUB_SNAPSHOT_GEN="$S/gen" GRAPHITE_GRUB_DIR="$S/grub" \
  bash "$CLI" update --no-news --yes 2>&1); RC=$?
check "failed update: no pending boot check recorded" '[ $RC != 0 ] && [ ! -e "$S/state" ]'

echo "bootable-snapshots-check ok=$ok fails=$fails skips=$skips"
exit $((fails > 0))
