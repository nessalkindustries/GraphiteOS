#!/usr/bin/env bash
# Build the Graphite ISO.
#  1. builds the local [graphite] overlay repo (tools/build-repo.sh) into out/graphite-repo
#  2. stages a temp copy of the archiso profile (the repo itself is never modified)
#  3. installs graphite-config + meta-packages from [graphite] into the ISO, and
#     embeds the installer tree (/opt/graphite) and the repo (/opt/graphite-repo)
#   ./build.sh [--release] [--nvidia]  -> natively on Arch (root + archiso + base-devel)
#   ./build.sh --container [--nvidia]  -> in a privileged archlinux container
# Reproducibility (docs/reproducible-builds.md):
#   SOURCE_DATE_EPOCH  defaults to the last git commit time (ISO label/version, mtimes)
#   GRAPHITE_SNAPSHOT  YYYY/MM/DD: install ISO packages from the Arch Linux Archive
#                      snapshot of that day instead of live mirrors (pinned package set)
# Build environment pin (docs/reproducible-builds.md): the container image is pinned by digest
#   (GRAPHITE_IMAGE) and archiso by version (GRAPHITE_ARCHISO, installed from the Arch Linux Archive).
#   With GRAPHITE_SNAPSHOT set, the container's own packages also come from that archive day.
# Signed repo (docs/package-repo.md): GRAPHITE_SIGN_KEY=<gpg key id> signs packages + db, and the
#   ISO checksum file (out/<iso>.sha256.asc, docs/verify-iso.md).
#   --release          refuse to build unless GRAPHITE_SIGN_KEY is set and the package snapshot is pinned
#                      (without it the ISO is a TEST BUILD: unsigned repo, no checksum signature)
# GRAPHITE_REPO_URL: remote [graphite] mirror (e.g. https://download.graphiteos.org/repo/$arch) that
#   installed systems update from; only used with a signed repo. Empty = local repo only.
# PKGCACHE (default /var/cache/graphite-pkg) is shared with the container so
# rebuilds and the QEMU harness (pacman CacheServer) don't re-download packages.
set -euo pipefail
cd "$(dirname "$0")"
NVIDIA=0; CONTAINER=0; RELEASE=0
for a in "$@"; do case $a in --nvidia) NVIDIA=1;; --container) CONTAINER=1;; --release) RELEASE=1;; *) echo "unknown arg $a"; exit 1;; esac; done
# --release refuses to build an ISO that could not be verified: it needs the signing key (signed repo
# + signed checksums) and a pinned package snapshot. Without it the ISO is a test build.
if [ "$RELEASE" = 1 ]; then
  [ -n "${GRAPHITE_SIGN_KEY:-}" ] || { echo "build.sh --release: refusing an unsigned build; set GRAPHITE_SIGN_KEY=<key fingerprint> (docs/verify-iso.md)" >&2; exit 1; }
  [ "${GRAPHITE_SNAPSHOT-x}" != live ] || { echo "build.sh --release: refusing GRAPHITE_SNAPSHOT=live; releases use a pinned archive day" >&2; exit 1; }
fi
OUT=${OUT:-$PWD/out}; WORK=${WORK:-/tmp/graphite-work}
PKGCACHE=${PKGCACHE:-/var/cache/graphite-pkg}
# our own packages come from the local repo; never reuse a stale same-version copy from the shared cache
sudo rm -f "$PKGCACHE"/graphite-*.pkg.tar.zst* 2>/dev/null || rm -f "$PKGCACHE"/graphite-*.pkg.tar.zst* 2>/dev/null || true
mkdir -p "$OUT"
if [ -z "${SOURCE_DATE_EPOCH:-}" ]; then
  SOURCE_DATE_EPOCH=$(git log -1 --format=%ct 2>/dev/null || date +%s)
fi
GRAPHITE_COMMIT=${GRAPHITE_COMMIT:-$(git rev-parse HEAD 2>/dev/null || echo unknown)}
GRAPHITE_IMAGE=${GRAPHITE_IMAGE:-docker.io/archlinux/archlinux@sha256:ef1b2d7b71ac9f1f5fe78b5ae66c3b3fa8f6f2a4486620233b7ed31b1d0c3aaf}
GRAPHITE_ARCHISO=${GRAPHITE_ARCHISO:-91-1}
# Installs are pinned to a tested archive day; default it so a plain ./build.sh cannot ship an
# unpinned installer (GRAPHITE_SNAPSHOT=live opts out explicitly, installs then need GRAPHITE_ALLOW_LIVE_MIRRORS=1)
GRAPHITE_SNAPSHOT=${GRAPHITE_SNAPSHOT-2026/11/06}
[ "$GRAPHITE_SNAPSHOT" = live ] && GRAPHITE_SNAPSHOT=""
export GRAPHITE_COMMIT SOURCE_DATE_EPOCH GRAPHITE_SNAPSHOT=${GRAPHITE_SNAPSHOT:-} GRAPHITE_SIGN_KEY=${GRAPHITE_SIGN_KEY:-} GRAPHITE_REPO_URL=${GRAPHITE_REPO_URL:-}

if [ "$CONTAINER" = 1 ]; then
  ENG=$(command -v podman || command -v docker) || { echo "need podman or docker"; exit 1; }
  ARGS=""; [ "$NVIDIA" = 1 ] && ARGS="--nvidia"
  sudo mkdir -p "$PKGCACHE"
  GNUPGMNT=""; [ -n "$GRAPHITE_SIGN_KEY" ] && GNUPGMNT="-v ${GNUPGHOME:-$HOME/.gnupg}:/root/.gnupg"
  # shellcheck disable=SC2086
  # no pids cap: podman's default (2048 tasks) can run out during mkarchiso's pacstrap; pacman then
  # cannot spawn gpg and reports "GPGME error: Inappropriate ioctl for device" / "missing required
  # signature" and deletes good cached packages as corrupted.
  exec sudo "$ENG" run --rm --pids-limit=-1 --privileged --network host -v "$PWD":/src -v "$OUT":/src/out $GNUPGMNT \
    -e GRAPHITE_COMMIT="$GRAPHITE_COMMIT" -e SOURCE_DATE_EPOCH="$SOURCE_DATE_EPOCH" -e GRAPHITE_SNAPSHOT="$GRAPHITE_SNAPSHOT" -e GRAPHITE_SIGN_KEY="$GRAPHITE_SIGN_KEY" -e GRAPHITE_REPO_URL="$GRAPHITE_REPO_URL" \
    -e GRAPHITE_IMAGE="$GRAPHITE_IMAGE" -e GRAPHITE_ARCHISO="$GRAPHITE_ARCHISO" \
    -v "$PKGCACHE":/var/cache/pacman/pkg "$GRAPHITE_IMAGE" \
    bash -c 'set -e
      if [ -n "$GRAPHITE_SNAPSHOT" ]; then echo "Server = https://archive.archlinux.org/repos/$GRAPHITE_SNAPSHOT/\$repo/os/\$arch" > /etc/pacman.d/mirrorlist; fi
      pacman -Syu --noconfirm --needed base-devel
      a=archiso-$GRAPHITE_ARCHISO-any.pkg.tar.zst
      [ -f /var/cache/pacman/pkg/$a ] || curl -fsSL -o /var/cache/pacman/pkg/$a https://archive.archlinux.org/packages/a/archiso/$a
      pacman -U --noconfirm --needed /var/cache/pacman/pkg/$a
      [ "$(pacman -Q archiso | cut -d" " -f2)" = "$GRAPHITE_ARCHISO" ] || { echo "archiso pin failed" >&2; exit 1; }
      cd /src && OUT=/src/out WORK=/tmp/work ./build.sh '"$ARGS"
fi

[ "$(id -u)" = 0 ] || exec sudo -E "$0" "$@"

# 1. overlay repo
REPO_OUT="$OUT/graphite-repo" ./tools/build-repo.sh
rm -f "$OUT/graphite-repo/graphite.url"
if [ -n "$GRAPHITE_REPO_URL" ] && [ -f "$OUT/graphite-repo/graphite.pub" ]; then echo "$GRAPHITE_REPO_URL" > "$OUT/graphite-repo/graphite.url"; fi

# 2. staged profile
PROFILE=$(mktemp -d); trap 'rm -rf "$PROFILE"' EXIT
tar --exclude=./out --exclude=./split --exclude=./.git --exclude=./graphite --exclude=./tests --exclude=./tools --exclude=./keys \
  -cf - . | tar -xf - -C "$PROFILE"
if [ -n "$GRAPHITE_SNAPSHOT" ]; then
  # pin core/extra/multilib to one Arch Linux Archive day: same inputs -> same package set
  ALA="https://archive.archlinux.org/repos/$GRAPHITE_SNAPSHOT/\$repo/os/\$arch"
  sed -i -E "s|^Include = /etc/pacman.d/mirrorlist|Server = $ALA|" "$PROFILE/pacman.conf"
  grep -q "archive.archlinux.org" "$PROFILE/pacman.conf" || { echo "snapshot pin failed" >&2; exit 1; }
fi
if [ -f "$OUT/graphite-repo/graphite.pub" ]; then
  # signed repo: trust exactly this key, require valid signatures on packages and db
  # the archlinux container image ships without the keyring's local master key
  pacman-key --list-secret-keys 2>/dev/null | grep -q . || pacman-key --init >/dev/null
  pacman-key --add "$OUT/graphite-repo/graphite.pub" >/dev/null
  pacman-key --lsign-key "$(cat "$OUT/graphite-repo/graphite.fpr")" >/dev/null
  printf '\n[graphite]\nSigLevel = Required\nServer = file://%s\n' "$OUT/graphite-repo" >> "$PROFILE/pacman.conf"
else
  printf '\n[graphite]\nSigLevel = Optional TrustAll\nServer = file://%s\n' "$OUT/graphite-repo" >> "$PROFILE/pacman.conf"
fi
# graphite-agent-model (~1.4 GB) and graphite-agent-voice-model (~60 MB), graphite-desktop
# dependencies, get no files in the live system: pacman.conf NoExtract's their models, which ship
# once, as the packages in /opt/graphite-repo that graphite-iso-install puts on the target. The
# live session can still try the agent offline: `graphite-agent setup-model` extracts the models
# from those packages into RAM.
{ echo "pipewire-jack"; echo "graphite-config"; echo "graphite-desktop"; echo "graphite-agent"; echo "graphite-gaming"; echo "graphite-dev"
  [ "$NVIDIA" = 1 ] && echo "graphite-nvidia"; } >> "$PROFILE/packages.x86_64"

# 3. embed installer tree + repo
A="$PROFILE/airootfs"
mkdir -p "$A/opt"
cp -a graphite "$A/opt/graphite"
# installer installs from the same archive day (graphite-iso-install)
if [ -n "$GRAPHITE_SNAPSHOT" ]; then echo "$GRAPHITE_SNAPSHOT" > "$A/opt/graphite/snapshot"; fi
cp -aL "$OUT/graphite-repo" "$A/opt/graphite-repo"
# mkarchiso resets airootfs modes to 0644 unless listed in file_permissions, so
# register every executable in graphite/ (install.sh, bin/*, scripts) as 0755.
while IFS= read -r f; do
  sed -i "/^file_permissions=(/a\\  [\"/opt/$f\"]=\"0:0:755\"" "$PROFILE/profiledef.sh"
done < <(find graphite -type f -perm -u+x | sort)
# distinct ISO name so the NVIDIA build never overwrites the standard ISO
[ "$NVIDIA" = 1 ] && sed -i 's/^iso_name=.*/iso_name="graphite-nvidia"/' "$PROFILE/profiledef.sh"

# offline fast-install image (docs/fast-install.md): the installed system prebuilt from the same
# package set, sha256 embedded; graphite-iso-install copies it instead of downloading.
# GRAPHITE_NO_IMAGE=1 builds a network-install-only ISO (smaller, slower installs).
if [ "${GRAPHITE_NO_IMAGE:-0}" != 1 ]; then
  PKGCACHE="$PKGCACHE" GRAPHITE_IMAGE_WORK="$WORK-image" ./tools/build-image.sh "$PROFILE/pacman.conf" "$A/opt/graphite-image"
  # the image is already zstd-compressed: store it as-is in the live squashfs. xz trying (and failing)
  # to shrink it took ~10 hours of the first fast-install ISO build.
  sed -i "s/^airootfs_image_tool_options=(\(.*\))$/airootfs_image_tool_options=(\1 '-action' 'uncompressed@name(graphite-root.sfs)')/" "$PROFILE/profiledef.sh"
  grep -q "uncompressed@name(graphite-root.sfs)" "$PROFILE/profiledef.sh" || { echo "could not set the image squashfs action" >&2; exit 1; }
fi

# build manifest: everything needed to rebuild the same ISO
{ echo "commit=$GRAPHITE_COMMIT"
  echo "SOURCE_DATE_EPOCH=$SOURCE_DATE_EPOCH"
  echo "snapshot=${GRAPHITE_SNAPSHOT:-live-mirrors}"
  echo "archiso=$(pacman -Q archiso | cut -d' ' -f2)"
  echo "image=${GRAPHITE_IMAGE:-native}"
  echo "repo_url=${GRAPHITE_REPO_URL:-none}"
  echo "install_image=$([ -f "$A/opt/graphite-image/graphite-root.sfs" ] && cut -d' ' -f1 "$A/opt/graphite-image/graphite-root.sfs.sha256" || echo none)"
  echo "signed_repo=$([ -n "$GRAPHITE_SIGN_KEY" ] && echo "$GRAPHITE_SIGN_KEY" || echo no)"
} > "$OUT/build-info.txt"
cp "$OUT/build-info.txt" "$A/opt/graphite/build-info.txt"

rm -rf "$WORK"
mkarchiso -v -w "$WORK" -o "$OUT" "$PROFILE"
ISO=$(ls -t "$OUT"/*.iso | head -1)
cp "$WORK/iso/graphite/pkglist.x86_64.txt" "$OUT/build-packages.txt" 2>/dev/null || true
(cd "$OUT" && sha256sum "$(basename "$ISO")" > "$(basename "$ISO").sha256")
# signed build (GRAPHITE_SIGN_KEY): detached signature of the checksum file with the repo signing key,
# plus the public key next to it. Users verify with tools/verify-iso.sh (docs/verify-iso.md).
if [ -n "$GRAPHITE_SIGN_KEY" ]; then
  ./tools/sign-checksums.sh "$OUT/$(basename "$ISO").sha256"
  cp "$OUT/graphite-repo/graphite.pub" "$OUT/graphite.pub"
else
  echo "NOTE: unsigned TEST BUILD (no GRAPHITE_SIGN_KEY): not for release. Releases: GRAPHITE_SIGN_KEY=<fingerprint> ./build.sh --release" >&2
fi
ls -lh "$OUT"/*.iso; cat "$OUT/build-info.txt"
