#!/usr/bin/env bash
# Build the Nessalk ISO.
#  1. builds the local [nessalk] overlay repo (tools/build-repo.sh) into out/nessalk-repo
#  2. stages a temp copy of the archiso profile (the repo itself is never modified)
#  3. installs nessalk-config + meta-packages from [nessalk] into the ISO, and
#     embeds the installer tree (/opt/nessalk) and the repo (/opt/nessalk-repo)
#   ./build.sh [--release] [--nvidia]  -> natively on Arch (root + archiso + base-devel)
#   ./build.sh --container [--nvidia]  -> in a privileged archlinux container
# Reproducibility (docs/reproducible-builds.md):
#   SOURCE_DATE_EPOCH  defaults to the last git commit time (ISO label/version, mtimes)
#   NESSALK_SNAPSHOT  YYYY/MM/DD: install ISO packages from the Arch Linux Archive
#                      snapshot of that day instead of live mirrors (pinned package set)
# Build environment pin (docs/reproducible-builds.md): the container image is pinned by digest
#   (NESSALK_IMAGE) and archiso by version (NESSALK_ARCHISO, installed from the Arch Linux Archive).
#   With NESSALK_SNAPSHOT set, the container's own packages also come from that archive day.
# Signed repo (docs/package-repo.md): NESSALK_SIGN_KEY=<gpg key id> signs packages + db, and the
#   ISO checksum file (out/<iso>.sha256.asc, docs/verify-iso.md).
#   --release          refuse to build unless NESSALK_SIGN_KEY is set and the package snapshot is pinned
#                      (without it the ISO is a TEST BUILD: unsigned repo, no checksum signature)
# NESSALK_REPO_URL: remote [nessalk] mirror (e.g. https://download.nessalkos.org/repo/$arch) that
#   installed systems update from; only used with a signed repo. Empty = local repo only.
# PKGCACHE (default /var/cache/nessalk-pkg) is shared with the container so
# rebuilds and the QEMU harness (pacman CacheServer) don't re-download packages.
set -euo pipefail
# Compatibility fallbacks for pre-rename GRAPHITE_* build environment variables
[ -z "${NESSALK_SIGN_KEY:-}" ] && [ -n "${GRAPHITE_SIGN_KEY:-}" ] && NESSALK_SIGN_KEY=$GRAPHITE_SIGN_KEY
[ -z "${NESSALK_REPO_URL:-}" ] && [ -n "${GRAPHITE_REPO_URL:-}" ] && NESSALK_REPO_URL=$GRAPHITE_REPO_URL
[ -z "${NESSALK_COMMIT:-}" ] && [ -n "${GRAPHITE_COMMIT:-}" ] && NESSALK_COMMIT=$GRAPHITE_COMMIT
[ -z "${NESSALK_IMAGE:-}" ] && [ -n "${GRAPHITE_IMAGE:-}" ] && NESSALK_IMAGE=$GRAPHITE_IMAGE
[ -z "${NESSALK_ARCHISO:-}" ] && [ -n "${GRAPHITE_ARCHISO:-}" ] && NESSALK_ARCHISO=$GRAPHITE_ARCHISO
[ -z "${NESSALK_SNAPSHOT+x}" ] && [ -n "${GRAPHITE_SNAPSHOT+x}" ] && NESSALK_SNAPSHOT=$GRAPHITE_SNAPSHOT
cd "$(dirname "$0")"
NVIDIA=0; CONTAINER=0; RELEASE=0
for a in "$@"; do case $a in --nvidia) NVIDIA=1;; --container) CONTAINER=1;; --release) RELEASE=1;; *) echo "unknown arg $a"; exit 1;; esac; done
# --release refuses to build an ISO that could not be verified: it needs the signing key (signed repo
# + signed checksums) and a pinned package snapshot. Without it the ISO is a test build.
if [ "$RELEASE" = 1 ]; then
  [ -n "${NESSALK_SIGN_KEY:-}" ] || { echo "build.sh --release: refusing an unsigned build; set NESSALK_SIGN_KEY=<key fingerprint> (docs/verify-iso.md)" >&2; exit 1; }
  [ "${NESSALK_SNAPSHOT-x}" != live ] || { echo "build.sh --release: refusing NESSALK_SNAPSHOT=live; releases use a pinned archive day" >&2; exit 1; }
fi
OUT=${OUT:-$PWD/out}; WORK=${WORK:-/tmp/nessalk-work}
PKGCACHE=${PKGCACHE:-/var/cache/nessalk-pkg}
# our own packages come from the local repo; never reuse a stale same-version copy from the shared cache
sudo rm -f "$PKGCACHE"/nessalk-*.pkg.tar.zst* 2>/dev/null || rm -f "$PKGCACHE"/nessalk-*.pkg.tar.zst* 2>/dev/null || true
mkdir -p "$OUT"
if [ -z "${SOURCE_DATE_EPOCH:-}" ]; then
  SOURCE_DATE_EPOCH=$(git log -1 --format=%ct 2>/dev/null || date +%s)
fi
NESSALK_COMMIT=${NESSALK_COMMIT:-$(git rev-parse HEAD 2>/dev/null || echo unknown)}
NESSALK_IMAGE=${NESSALK_IMAGE:-docker.io/archlinux/archlinux@sha256:ef1b2d7b71ac9f1f5fe78b5ae66c3b3fa8f6f2a4486620233b7ed31b1d0c3aaf}
NESSALK_ARCHISO=${NESSALK_ARCHISO:-91-1}
# Installs are pinned to a tested archive day; default it so a plain ./build.sh cannot ship an
# unpinned installer (NESSALK_SNAPSHOT=live opts out explicitly, installs then need NESSALK_ALLOW_LIVE_MIRRORS=1)
NESSALK_SNAPSHOT=${NESSALK_SNAPSHOT-2026/11/06}
[ "$NESSALK_SNAPSHOT" = live ] && NESSALK_SNAPSHOT=""
export NESSALK_COMMIT SOURCE_DATE_EPOCH NESSALK_SNAPSHOT=${NESSALK_SNAPSHOT:-} NESSALK_SIGN_KEY=${NESSALK_SIGN_KEY:-} NESSALK_REPO_URL=${NESSALK_REPO_URL:-}

if [ "$CONTAINER" = 1 ]; then
  ENG=$(command -v podman || command -v docker) || { echo "need podman or docker"; exit 1; }
  ARGS=""; [ "$NVIDIA" = 1 ] && ARGS="--nvidia"
  sudo mkdir -p "$PKGCACHE"
  GNUPGMNT=""; [ -n "$NESSALK_SIGN_KEY" ] && GNUPGMNT="-v ${GNUPGHOME:-$HOME/.gnupg}:/root/.gnupg"
  # shellcheck disable=SC2086
  # no pids cap: podman's default (2048 tasks) can run out during mkarchiso's pacstrap; pacman then
  # cannot spawn gpg and reports "GPGME error: Inappropriate ioctl for device" / "missing required
  # signature" and deletes good cached packages as corrupted.
  exec sudo "$ENG" run --rm --pids-limit=-1 --privileged --network host -v "$PWD":/src -v "$OUT":/src/out $GNUPGMNT \
    -e NESSALK_COMMIT="$NESSALK_COMMIT" -e SOURCE_DATE_EPOCH="$SOURCE_DATE_EPOCH" -e NESSALK_SNAPSHOT="$NESSALK_SNAPSHOT" -e NESSALK_SIGN_KEY="$NESSALK_SIGN_KEY" -e NESSALK_REPO_URL="$NESSALK_REPO_URL" \
    -e NESSALK_IMAGE="$NESSALK_IMAGE" -e NESSALK_ARCHISO="$NESSALK_ARCHISO" \
    -v "$PKGCACHE":/var/cache/pacman/pkg "$NESSALK_IMAGE" \
    bash -c 'set -e
      if [ -n "$NESSALK_SNAPSHOT" ]; then echo "Server = https://archive.archlinux.org/repos/$NESSALK_SNAPSHOT/\$repo/os/\$arch" > /etc/pacman.d/mirrorlist; fi
      pacman -Syu --noconfirm --needed base-devel
      a=archiso-$NESSALK_ARCHISO-any.pkg.tar.zst
      [ -f /var/cache/pacman/pkg/$a ] || curl -fsSL -o /var/cache/pacman/pkg/$a https://archive.archlinux.org/packages/a/archiso/$a
      pacman -U --noconfirm --needed /var/cache/pacman/pkg/$a
      [ "$(pacman -Q archiso | cut -d" " -f2)" = "$NESSALK_ARCHISO" ] || { echo "archiso pin failed" >&2; exit 1; }
      cd /src && OUT=/src/out WORK=/tmp/work ./build.sh '"$ARGS"
fi

[ "$(id -u)" = 0 ] || exec sudo -E "$0" "$@"

# 1. overlay repo
REPO_OUT="$OUT/nessalk-repo" ./tools/build-repo.sh
rm -f "$OUT/nessalk-repo/nessalk.url"
if [ -n "$NESSALK_REPO_URL" ] && [ -f "$OUT/nessalk-repo/nessalk.pub" ]; then echo "$NESSALK_REPO_URL" > "$OUT/nessalk-repo/nessalk.url"; fi

# 2. staged profile
PROFILE=$(mktemp -d); trap 'rm -rf "$PROFILE"' EXIT
tar --exclude=./out --exclude=./split --exclude=./.git --exclude=./nessalk --exclude=./tests --exclude=./tools --exclude=./keys \
  -cf - . | tar -xf - -C "$PROFILE"
if [ -n "$NESSALK_SNAPSHOT" ]; then
  # pin core/extra/multilib to one Arch Linux Archive day: same inputs -> same package set
  ALA="https://archive.archlinux.org/repos/$NESSALK_SNAPSHOT/\$repo/os/\$arch"
  sed -i -E "s|^Include = /etc/pacman.d/mirrorlist|Server = $ALA|" "$PROFILE/pacman.conf"
  grep -q "archive.archlinux.org" "$PROFILE/pacman.conf" || { echo "snapshot pin failed" >&2; exit 1; }
fi
if [ -f "$OUT/nessalk-repo/nessalk.pub" ]; then
  # signed repo: trust exactly this key, require valid signatures on packages and db
  # the archlinux container image ships without the keyring's local master key
  pacman-key --list-secret-keys 2>/dev/null | grep -q . || pacman-key --init >/dev/null
  pacman-key --add "$OUT/nessalk-repo/nessalk.pub" >/dev/null
  pacman-key --lsign-key "$(cat "$OUT/nessalk-repo/nessalk.fpr")" >/dev/null
  printf '\n[nessalk]\nSigLevel = Required\nServer = file://%s\n' "$OUT/nessalk-repo" >> "$PROFILE/pacman.conf"
else
  printf '\n[nessalk]\nSigLevel = Optional TrustAll\nServer = file://%s\n' "$OUT/nessalk-repo" >> "$PROFILE/pacman.conf"
fi
# nessalk-agent-model (~1.4 GB) and nessalk-agent-voice-model (~60 MB), nessalk-desktop
# dependencies, get no files in the live system: pacman.conf NoExtract's their models, which ship
# once, as the packages in /opt/nessalk-repo that nessalk-iso-install puts on the target. The
# live session can still try the agent offline: `nessalk-agent setup-model` extracts the models
# from those packages into RAM.
{ echo "pipewire-jack"; echo "nessalk-config"; echo "nessalk-desktop"; echo "nessalk-agent"; echo "nessalk-gaming"; echo "nessalk-dev"
  [ "$NVIDIA" = 1 ] && echo "nessalk-nvidia"; } >> "$PROFILE/packages.x86_64"

# 3. embed installer tree + repo
A="$PROFILE/airootfs"
mkdir -p "$A/opt"
cp -a nessalk "$A/opt/nessalk"
# installer installs from the same archive day (nessalk-iso-install)
if [ -n "$NESSALK_SNAPSHOT" ]; then echo "$NESSALK_SNAPSHOT" > "$A/opt/nessalk/snapshot"; fi
cp -aL "$OUT/nessalk-repo" "$A/opt/nessalk-repo"
# mkarchiso resets airootfs modes to 0644 unless listed in file_permissions, so
# register every executable in nessalk/ (install.sh, bin/*, scripts) as 0755.
while IFS= read -r f; do
  sed -i "/^file_permissions=(/a\\  [\"/opt/$f\"]=\"0:0:755\"" "$PROFILE/profiledef.sh"
done < <(find nessalk -type f -perm -u+x | sort)
# distinct ISO name so the NVIDIA build never overwrites the standard ISO
[ "$NVIDIA" = 1 ] && sed -i 's/^iso_name=.*/iso_name="nessalk-nvidia"/' "$PROFILE/profiledef.sh"

# offline fast-install image (docs/fast-install.md): the installed system prebuilt from the same
# package set, sha256 embedded; nessalk-iso-install copies it instead of downloading.
# NESSALK_NO_IMAGE=1 builds a network-install-only ISO (smaller, slower installs).
if [ "${NESSALK_NO_IMAGE:-0}" != 1 ]; then
  PKGCACHE="$PKGCACHE" NESSALK_IMAGE_WORK="$WORK-image" ./tools/build-image.sh "$PROFILE/pacman.conf" "$A/opt/nessalk-image"
  # the image is already zstd-compressed: store it as-is in the live squashfs. xz trying (and failing)
  # to shrink it took ~10 hours of the first fast-install ISO build.
  sed -i "s/^airootfs_image_tool_options=(\(.*\))$/airootfs_image_tool_options=(\1 '-action' 'uncompressed@name(nessalk-root.sfs)')/" "$PROFILE/profiledef.sh"
  grep -q "uncompressed@name(nessalk-root.sfs)" "$PROFILE/profiledef.sh" || { echo "could not set the image squashfs action" >&2; exit 1; }
fi

# build manifest: everything needed to rebuild the same ISO
{ echo "commit=$NESSALK_COMMIT"
  echo "SOURCE_DATE_EPOCH=$SOURCE_DATE_EPOCH"
  echo "snapshot=${NESSALK_SNAPSHOT:-live-mirrors}"
  echo "archiso=$(pacman -Q archiso | cut -d' ' -f2)"
  echo "image=${NESSALK_IMAGE:-native}"
  echo "repo_url=${NESSALK_REPO_URL:-none}"
  echo "install_image=$([ -f "$A/opt/nessalk-image/nessalk-root.sfs" ] && cut -d' ' -f1 "$A/opt/nessalk-image/nessalk-root.sfs.sha256" || echo none)"
  echo "signed_repo=$([ -n "$NESSALK_SIGN_KEY" ] && echo "$NESSALK_SIGN_KEY" || echo no)"
} > "$OUT/build-info.txt"
cp "$OUT/build-info.txt" "$A/opt/nessalk/build-info.txt"

rm -rf "$WORK"
mkarchiso -v -w "$WORK" -o "$OUT" "$PROFILE"
ISO=$(ls -t "$OUT"/*.iso | head -1)
cp "$WORK/iso/nessalk/pkglist.x86_64.txt" "$OUT/build-packages.txt" 2>/dev/null || true
(cd "$OUT" && sha256sum "$(basename "$ISO")" > "$(basename "$ISO").sha256")
# signed build (NESSALK_SIGN_KEY): detached signature of the checksum file with the repo signing key,
# plus the public key next to it. Users verify with tools/verify-iso.sh (docs/verify-iso.md).
if [ -n "$NESSALK_SIGN_KEY" ]; then
  ./tools/sign-checksums.sh "$OUT/$(basename "$ISO").sha256"
  cp "$OUT/nessalk-repo/nessalk.pub" "$OUT/nessalk.pub"
else
  echo "NOTE: unsigned TEST BUILD (no NESSALK_SIGN_KEY): not for release. Releases: NESSALK_SIGN_KEY=<fingerprint> ./build.sh --release" >&2
fi
ls -lh "$OUT"/*.iso; cat "$OUT/build-info.txt"
