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
# "pacman -r ROOT -Qlq" lists absolute paths that include ROOT (e.g. /work/w-image/root/var/log/old/).
# Strip that prefix (literal, via awk index/substr: no regex, trailing slashes on ROOT are ignored)
# and the trailing slash, giving paths relative to ROOT as find prints them (var/log/old).
strip_root() {
  local r=$1; while [[ $r == */ && $r != / ]]; do r=${r%/}; done
  awk -v pre="$r" 'index($0, pre "/") == 1 { $0 = substr($0, length(pre) + 2) } { sub(/\/$/, ""); print }'
}
clean_root() {
  local r=$1 owned d p
  owned=$(mktemp)
  # paths that packages own stay, so pacman -Qk is clean on the installed system (run 7: deleting
  # /var/log/old/ broke "pacman -Qk filesystem"); only unowned leftovers go. Tests: GRAPHITE_IMAGE_OWNED_LIST.
  if [[ -n ${GRAPHITE_IMAGE_OWNED_LIST:-} ]]; then strip_root "$r" < "$GRAPHITE_IMAGE_OWNED_LIST" | sort -u > "$owned"
  elif pacman -r "$r" -Qlq >/dev/null 2>&1; then pacman -r "$r" -Qlq | strip_root "$r" | sort -u > "$owned"
  else : > "$owned"; fi
  rm -rf "$r/etc/pacman.d/gnupg"
  rm -f "$r/etc/machine-id" "$r/var/lib/dbus/machine-id" "$r/var/lib/systemd/random-seed" \
        "$r/etc/brlapi.key" "$r/etc/iscsi/initiatorname.iscsi" "$r/etc/nvme/hostid" "$r/etc/nvme/hostnqn" \
        "$r/var/cache/ldconfig/aux-cache" "$r"/etc/ssh/ssh_host_*
  for d in var/cache/pacman/pkg var/lib/pacman/sync var/log tmp root home; do
    [[ -d $r/$d ]] || continue
    while IFS= read -r p; do
      grep -qxF "$p" "$owned" && continue
      if [[ -d $r/$p && ! -L $r/$p ]]; then rmdir "$r/$p" 2>/dev/null || true; else rm -f "$r/$p"; fi
    done < <(cd "$r" && find "$d" -mindepth 1 -depth -print)
  done
  rm -f "$owned" "$r"/boot/initramfs-*.img   # initramfs: built per machine (HOOKS, autodetect) by the installer
}
if [[ ${1:-} == --clean ]]; then clean_root "${2:?ROOT}"; exit 0; fi
CONF=${1:?pacman.conf}; OUTDIR=${2:?outdir}
[[ $(id -u) == 0 ]] || { echo "build-image.sh: run as root" >&2; exit 1; }
IW=${GRAPHITE_IMAGE_WORK:-/tmp/graphite-image-work}
ROOT=$IW/root; rm -rf "$IW"; mkdir -p "$ROOT" "$OUTDIR"
mapfile -t BASE < <(sed -e 's/#.*//' -e '/^[[:space:]]*$/d' graphite/packages/base.txt)
PKGS=("${BASE[@]}" pipewire-jack graphite-config graphite-desktop graphite-agent graphite-agent-model graphite-agent-voice-model graphite-gaming graphite-dev)
# image pacman.conf: the ISO profile's (pinned archive day + [graphite]); packages stay in the build cache
C=$IW/pacman.conf; cp "$CONF" "$C"
sed -i '/^NoExtract/d' "$C"
if [[ -n ${PKGCACHE:-} ]]; then sed -i "/^\[options\]/a CacheDir = $PKGCACHE" "$C"; fi
echo "== image: pacstrap ${#PKGS[@]} targets $(date '+%F %T %Z')"
# -c host cache, -G no host keyring copy, -M no host mirrorlist copy (the installer writes both per machine)
# The agent model packages are in the image too (pre-extracted): the installer then skips reading and
# unpacking 1.4 GB from the ISO repo (run 7: ~245 s of step 8). The ISO repo keeps its copy for the
# live session and the network install, which are unchanged.
pacstrap -C "$C" -c -G -M "$ROOT" "${PKGS[@]}"
for m in graphite-agent-model graphite-agent-voice-model; do
  pacman -r "$ROOT" -Q "$m" >/dev/null 2>&1 || { echo "build-image.sh: $m missing from the image" >&2; exit 1; }
done
pacman -r "$ROOT" -Q > "$OUTDIR/packages.txt"
clean_root "$ROOT"
# gate: every package file is still there (what the first-boot selftest checks with pacman -Qk)
missing=$(pacman -r "$ROOT" -Qkq 2>/dev/null || true)
[[ -z $missing ]] || { echo "build-image.sh: package files missing after cleanup:" >&2; head -20 <<<"$missing" >&2; exit 1; }
echo "== image: pacman -Qk clean ($(wc -l < "$OUTDIR/packages.txt") packages)"
# --profile desktop: files owned only by graphite-gaming/graphite-dev and the dependencies -Rns would
# remove with them. The installer skips them while copying, then drops those packages from the
# local db (pacman -Rns --dbonly): same result as copying everything and removing them (run 7: 81 s).
mapfile -t DESK < <(pacman -r "$ROOT" -Rsp --print-format '%n' graphite-gaming graphite-dev)
((${#DESK[@]})) || { echo "build-image.sh: could not resolve the desktop-profile removal set" >&2; exit 1; }
printf '%s\n' "${DESK[@]}" > "$OUTDIR/desktop-remove.txt"
mapfile -t KEEP < <(comm -23 <(pacman -r "$ROOT" -Qq | sort) <(printf '%s\n' "${DESK[@]}" | sort))
comm -23 <(pacman -r "$ROOT" -Qlq "${DESK[@]}" | strip_root "$ROOT" | sort -u) <(pacman -r "$ROOT" -Qlq "${KEEP[@]}" | strip_root "$ROOT" | sort -u) > "$IW/desk-paths"
grep -v '/$' "$IW/desk-paths" | sed 's#^/##' > "$OUTDIR/desktop-exclude.txt" || true
grep '/$' "$IW/desk-paths" | sed 's#^/##; s#/$##' | sort -r > "$OUTDIR/desktop-dirs.txt" || true
echo "== image: desktop profile skips $(wc -l < "$OUTDIR/desktop-exclude.txt") files of ${#DESK[@]} packages"
size=$(du -sb "$ROOT" | cut -f1)
SFS=$OUTDIR/graphite-root.sfs; rm -f "$SFS"
echo "== image: mksquashfs ($size bytes) $(date '+%F %T %Z')"
# mksquashfs reads SOURCE_DATE_EPOCH from the environment (it refuses -mkfs-time/-all-time with it)
mksquashfs "$ROOT" "$SFS" -comp zstd -Xcompression-level 19 -b 1M -noappend -no-progress
(cd "$OUTDIR" && sha256sum graphite-root.sfs > graphite-root.sfs.sha256)
{ echo "format=squashfs-zstd"; echo "profile=full"; echo "packages=$(wc -l < "$OUTDIR/packages.txt")"
  echo "unpacked_bytes=$size"; echo "image_bytes=$(stat -c %s "$SFS")"
  echo "commit=${GRAPHITE_COMMIT:-unknown}"; echo "snapshot=${GRAPHITE_SNAPSHOT:-live}"; } > "$OUTDIR/image-info.txt"
cat "$OUTDIR/image-info.txt"
rm -rf "$IW"
echo "== image: done $(date '+%F %T %Z')"
