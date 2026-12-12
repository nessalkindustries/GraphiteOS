#!/usr/bin/env bash
# Build the real Graphite packages with makepkg on a non-Arch box ($0: an official Arch bootstrap
# tarball unpacked into a directory, entered with chroot inside a private mount namespace, so the
# host is not changed: no host mounts survive, nothing is installed on the host).
#   tools/arch-chroot-build.sh setup                  download + verify + unpack the bootstrap, install base-devel
#   GRAPHITE_PKGS="graphite-config" tools/arch-chroot-build.sh build [OUT_DIR]
#                                                     makepkg + repo-add via tools/build-repo.sh (default OUT_DIR: out/chroot-repo)
#   tools/arch-chroot-build.sh shell                  interactive shell in the chroot
#   tools/arch-chroot-build.sh clean                  delete the chroot
# Needs: root (sudo -n), tar + zstd, curl, util-linux (unshare). Uses ~1.5 GB for the chroot.
# Env: GRAPHITE_CHROOT (default /workspace/archroot-build, keep it OUTSIDE dist/build/out/.cache
#      folders that a box reset wipes), GRAPHITE_PKGS (default: all packages), SOURCE_DATE_EPOCH
#      (default: last commit time), GRAPHITE_PKGREL_BUMP (as build-repo.sh).
# Builds are UNSIGNED: sign them afterwards on the machine that holds the key (docs/package-repo.md).
set -euo pipefail
cd "$(dirname "$0")/.."
ROOTBASE=${GRAPHITE_CHROOT:-/workspace/archroot-build}
R=$ROOTBASE/root.x86_64
MIRROR=${GRAPHITE_CHROOT_MIRROR:-https://geo.mirror.pkgbuild.com}
SUDO=""; [[ $EUID -eq 0 ]] || SUDO="sudo -n"
die() { echo "arch-chroot-build: $*" >&2; exit 1; }

enter() {   # enter CMD...  (private mount namespace; /proc, /dev, tmpfs /tmp; resolv.conf copied in)
  # shellcheck disable=SC2016
  $SUDO unshare --mount --pid --fork --propagation private bash -c '
    set -e; R=$1; shift
    mount --bind "$R" "$R"; mount -t proc proc "$R/proc"; mount --rbind /dev "$R/dev"; mount --make-rslave "$R/dev"
    mount -t tmpfs tmpfs "$R/tmp"; cp /etc/resolv.conf "$R/etc/resolv.conf"
    exec chroot "$R" "$@"' _ "$R" "$@"
}

setup() {
  command -v zstd >/dev/null || die "zstd is required (apt-get install zstd)"
  mkdir -p "$ROOTBASE"
  local t=$ROOTBASE/bootstrap.tar.zst
  if [[ ! -f $t ]]; then curl -fSL -o "$t" "$MIRROR/iso/latest/archlinux-bootstrap-x86_64.tar.zst"; fi
  local want; want=$(curl -fsSL "$MIRROR/iso/latest/sha256sums.txt" | awk '/archlinux-bootstrap-x86_64.tar.zst$/{print $1; exit}')
  [[ -n $want ]] || die "could not read the bootstrap checksum from $MIRROR"
  if [[ $(sha256sum "$t" | cut -d' ' -f1) != "$want" ]]; then
    rm -f "$t"; curl -fSL -o "$t" "$MIRROR/iso/latest/archlinux-bootstrap-x86_64.tar.zst"
    [[ $(sha256sum "$t" | cut -d' ' -f1) == "$want" ]] || die "bootstrap checksum mismatch"
  fi
  if [[ ! -x $R/usr/bin/pacman ]]; then
    $SUDO rm -rf "$R"; $SUDO tar --zstd -xpf "$t" -C "$ROOTBASE" 2> >(grep -v 'unknown extended header' >&2)
  fi
  echo "Server = $MIRROR/\$repo/os/\$arch" | $SUDO tee "$R/etc/pacman.d/mirrorlist" >/dev/null
  enter /bin/bash -c 'pacman-key --init >/dev/null 2>&1 && pacman-key --populate archlinux >/dev/null 2>&1
    pacman -Syu --noconfirm --needed base-devel git && makepkg --version | head -1'
}

build() {
  [[ -x $R/usr/bin/makepkg ]] || die "chroot not set up: run '$0 setup' first"
  local out=${1:-$PWD/out/chroot-repo}
  : "${SOURCE_DATE_EPOCH:=$(git log -1 --format=%ct 2>/dev/null || date +%s)}"
  $SUDO rm -rf "$R/src" "$R/repo"; $SUDO mkdir -p "$R/src" "$R/repo"
  # tracked files of the current working tree (includes uncommitted edits, excludes untracked and .git)
  git ls-files -z | tar --null -T - -cf - | $SUDO tar -xf - -C "$R/src"
  enter /bin/bash -c "set -e; cd /src && REPO_OUT=/repo SOURCE_DATE_EPOCH=$SOURCE_DATE_EPOCH GRAPHITE_PKGS='${GRAPHITE_PKGS:-}' GRAPHITE_PKGREL_BUMP='${GRAPHITE_PKGREL_BUMP:-}' GRAPHITE_SRCDEST=/var/cache/srcdest tools/build-repo.sh"
  mkdir -p "$out"; $SUDO cp -a "$R/repo/." "$out/"; $SUDO chown -R "$(id -u):$(id -g)" "$out"
  { echo "built-in-chroot: $(enter /bin/bash -c 'pacman -Q pacman | tr " " "-"')"; echo "SOURCE_DATE_EPOCH=$SOURCE_DATE_EPOCH"; } > "$out/chroot-build-info.txt"
  ls -1 "$out"
}

case ${1:-} in
  setup) setup ;;
  build) shift; build "$@" ;;
  shell) enter /bin/bash ;;
  clean) $SUDO rm -rf "$R"; echo "removed $R (the downloaded tarball is kept: $ROOTBASE/bootstrap.tar.zst)" ;;
  -h|--help|"") sed -n '2,15p' "$0" ;;
  *) die "unknown command $1" ;;
esac
