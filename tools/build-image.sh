#!/usr/bin/env bash
# Build the offline fast-install image (docs/fast-install.md): a pacstrapped root with exactly the
# package set graphite-iso-install's network path installs for --profile full (base list + the
# Graphite packages, minus the agent model packages, which the installer takes from the ISO repo),
# cleaned of every per-machine secret/ID, packed as a zstd squashfs with its sha256 next to it.
#   tools/build-image.sh PACMAN_CONF OUTDIR      (root; used by build.sh)
#   tools/build-image.sh --clean ROOT            (only the per-machine cleanup; tests use it)
# Env: GRAPHITE_IMAGE_WORK (scratch, default /tmp/graphite-image-work), PKGCACHE, SOURCE_DATE_EPOCH.
set -euo pipefail
cd "$(dirname "$0")/.."
# Files package install hooks create per machine (same list as #83's live hook, plus the pacman
# keyring master key, machine-id, random seed and ssh host keys). The installer makes fresh ones.
clean_root() {
  local r=$1
  rm -rf "$r/etc/pacman.d/gnupg"
  rm -f "$r/etc/machine-id" "$r/var/lib/dbus/machine-id" "$r/var/lib/systemd/random-seed" \
        "$r/etc/brlapi.key" "$r/etc/iscsi/initiatorname.iscsi" "$r/etc/nvme/hostid" "$r/etc/nvme/hostnqn" \
        "$r/var/cache/ldconfig/aux-cache" "$r"/etc/ssh/ssh_host_*
  find "$r/var/cache/pacman/pkg" "$r/var/lib/pacman/sync" "$r/var/log" "$r/tmp" "$r/root" -mindepth 1 -delete 2>/dev/null || true
  find "$r/home" -mindepth 1 -delete 2>/dev/null || true
  rm -f "$r"/boot/initramfs-*.img   # built per machine (HOOKS, autodetect) by the installer
}
if [[ ${1:-} == --clean ]]; then clean_root "${2:?ROOT}"; exit 0; fi
CONF=${1:?pacman.conf}; OUTDIR=${2:?outdir}
[[ $(id -u) == 0 ]] || { echo "build-image.sh: run as root" >&2; exit 1; }
IW=${GRAPHITE_IMAGE_WORK:-/tmp/graphite-image-work}
ROOT=$IW/root; rm -rf "$IW"; mkdir -p "$ROOT" "$OUTDIR"
mapfile -t BASE < <(sed -e 's/#.*//' -e '/^[[:space:]]*$/d' graphite/packages/base.txt)
PKGS=("${BASE[@]}" pipewire-jack graphite-config graphite-desktop graphite-agent graphite-gaming graphite-dev)
# image pacman.conf: the ISO profile's (pinned archive day + [graphite]); packages stay in the build cache
C=$IW/pacman.conf; cp "$CONF" "$C"
sed -i '/^NoExtract/d' "$C"
if [[ -n ${PKGCACHE:-} ]]; then sed -i "/^\[options\]/a CacheDir = $PKGCACHE" "$C"; fi
echo "== image: pacstrap ${#PKGS[@]} targets $(date '+%F %T %Z')"
# -c host cache, -G no host keyring copy, -M no host mirrorlist copy (the installer writes both per machine)
# The agent model packages (~1.5 GB) are dependencies of graphite-agent but are not put in the image:
# graphite-iso-install installs them from the ISO repo (pacman -U, signature checked) right after the
# copy, so they are on the ISO once. --assume-installed lets pacstrap resolve graphite-agent without them.
REPO=$(sed -n '/^\[graphite\]/,/^\[/s#^Server = file://##p' "$C" | head -1)
AI=()
for m in graphite-agent-model graphite-agent-voice-model; do
  f=$(ls "$REPO/$m"-[0-9]*.pkg.tar.zst 2>/dev/null | head -1) || true
  [[ -n $f ]] || { echo "build-image.sh: $m not found in $REPO" >&2; exit 1; }
  v=${f##*/"$m"-}; v=${v%.pkg.tar.zst}; v=${v%-*}
  AI+=(--assume-installed "$m=$v")
done
pacstrap -C "$C" -c -G -M "$ROOT" "${PKGS[@]}" "${AI[@]}"
for m in graphite-agent-model graphite-agent-voice-model; do
  if pacman -r "$ROOT" -Q "$m" >/dev/null 2>&1; then echo "build-image.sh: $m must not be in the image (installed from the ISO repo)" >&2; exit 1; fi
done
pacman -r "$ROOT" -Q > "$OUTDIR/packages.txt"
clean_root "$ROOT"
size=$(du -sb "$ROOT" | cut -f1)
SFS=$OUTDIR/graphite-root.sfs; rm -f "$SFS"
echo "== image: mksquashfs ($size bytes) $(date '+%F %T %Z')"
T=(); if [[ -n ${SOURCE_DATE_EPOCH:-} ]]; then T=(-mkfs-time "$SOURCE_DATE_EPOCH" -all-time "$SOURCE_DATE_EPOCH"); fi
mksquashfs "$ROOT" "$SFS" -comp zstd -Xcompression-level 19 -b 1M -noappend -no-progress "${T[@]}"
(cd "$OUTDIR" && sha256sum graphite-root.sfs > graphite-root.sfs.sha256)
{ echo "format=squashfs-zstd"; echo "profile=full"; echo "packages=$(wc -l < "$OUTDIR/packages.txt")"
  echo "unpacked_bytes=$size"; echo "image_bytes=$(stat -c %s "$SFS")"
  echo "commit=${GRAPHITE_COMMIT:-unknown}"; echo "snapshot=${GRAPHITE_SNAPSHOT:-live}"; } > "$OUTDIR/image-info.txt"
cat "$OUTDIR/image-info.txt"
rm -rf "$IW"
echo "== image: done $(date '+%F %T %Z')"
