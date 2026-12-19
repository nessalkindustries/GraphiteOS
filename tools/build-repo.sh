#!/usr/bin/env bash
# Build the local [graphite] overlay repo (graphite-config + meta-packages)
# into ${REPO_OUT:-out/graphite-repo}. Needs Arch (makepkg/repo-add); as root it
# builds as an unprivileged 'builder' user (makepkg refuses to run as root).
#   tools/build-repo.sh              # on Arch
#   tools/build-repo.sh --container  # anywhere with podman/docker
# GRAPHITE_SIGN_KEY=<gpg key id>: detach-sign every package, sign the repo db
# (repo-add --sign --verify) and export the public key as graphite.pub.
set -euo pipefail
cd "$(dirname "$0")/.."
REPO_OUT=${REPO_OUT:-$PWD/out/graphite-repo}
GRAPHITE_IMAGE=${GRAPHITE_IMAGE:-docker.io/archlinux/archlinux@sha256:ef1b2d7b71ac9f1f5fe78b5ae66c3b3fa8f6f2a4486620233b7ed31b1d0c3aaf}
if [[ ${1:-} == --container ]]; then
  ENG=$(command -v podman || command -v docker) || { echo "need podman or docker" >&2; exit 1; }
  mkdir -p "$REPO_OUT"; SRCCACHE=${GRAPHITE_SRCDEST:-$PWD/out/srcdest}; mkdir -p "$SRCCACHE"
  exec sudo "$ENG" run --rm --pids-limit=-1 --network host -v "$PWD":/src:ro -v "$REPO_OUT":/repo -v "$SRCCACHE":/srcdest -e GRAPHITE_SRCDEST=/srcdest \
    -e GRAPHITE_SIGN_KEY="${GRAPHITE_SIGN_KEY:-}" -e SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-}" -e GRAPHITE_PKGREL_BUMP="${GRAPHITE_PKGREL_BUMP:-}" ${GRAPHITE_SIGN_KEY:+-v ${GNUPGHOME:-$HOME/.gnupg}:/root/.gnupg} "$GRAPHITE_IMAGE" \
    bash -c "pacman -Sy --noconfirm --needed base-devel >/dev/null && REPO_OUT=/repo /src/tools/build-repo.sh"
fi
command -v makepkg >/dev/null || { echo "makepkg not found (use --container)" >&2; exit 1; }
# fixed build path: makepkg records it in .BUILDINFO, so a random path breaks reproducibility
WORK=${GRAPHITE_REPO_WORK:-/tmp/graphite-repo-build}; rm -rf "$WORK"; mkdir -p "$WORK"; trap 'rm -rf "$WORK"' EXIT
cp -r graphite "$WORK/graphite"
mkdir -p "$REPO_OUT"
# makepkg download cache, kept between builds: graphite-agent-model's GGUF is ~1.4 GB
SRCDEST=${GRAPHITE_SRCDEST:-$PWD/out/srcdest}; mkdir -p "$SRCDEST"
run() { if [[ $EUID -eq 0 ]]; then runuser -u builder -- "$@"; else "$@"; fi; }
if [[ $EUID -eq 0 ]]; then id builder >/dev/null 2>&1 || useradd -m builder; chown -R builder "$WORK" "$SRCDEST"; fi
# GRAPHITE_PKGREL_BUMP=N: append .N to every pkgrel (test builds of a "newer" repo: tests/qemu-install.py)
if [[ -n ${GRAPHITE_PKGREL_BUMP:-} ]]; then sed -i -E "s/^pkgrel=([0-9]+)$/pkgrel=\\1.$GRAPHITE_PKGREL_BUMP/" "$WORK"/graphite/pkgs/*/PKGBUILD; fi
# GRAPHITE_PKGS="graphite-config ...": build only these packages (default: all; the keyring is added only for the default set)
if [[ -n ${GRAPHITE_PKGS:-} ]]; then read -r -a pkgs <<<"$GRAPHITE_PKGS"
else pkgs=(graphite-config graphite-meta graphite-themes graphite-agent graphite-agent-model graphite-agent-voice-model); fi
if [[ -n ${GRAPHITE_SIGN_KEY:-} ]] && { [[ -z ${GRAPHITE_PKGS:-} ]] || [[ " ${GRAPHITE_PKGS} " == *" graphite-keyring "* ]]; }; then
  # graphite-keyring: the signing key + any extra public keys in keys/*.asc (rotation)
  KR="$WORK/keyring"; mkdir -p "$KR"
  { gpg --batch --armor --export "$GRAPHITE_SIGN_KEY"; cat keys/*.asc 2>/dev/null || true; } > "$KR/graphite.asc"
  G=$(mktemp -d); gpg --homedir "$G" --batch --quiet --import "$KR/graphite.asc" 2>/dev/null
  gpg --homedir "$G" --batch --export > "$KR/graphite.gpg"
  gpg --homedir "$G" --batch --with-colons --list-keys | awk -F: '/^pub/{p=1;next} p&&/^fpr/{print $10":4:";p=0}' > "$KR/graphite-trusted"
  rm -rf "$G"
  grep -v -e '^#' -e '^$' keys/revoked 2>/dev/null > "$KR/graphite-revoked" || : > "$KR/graphite-revoked"
  while IFS= read -r r; do sed -i "/^$r:/d" "$KR/graphite-trusted"; done < "$KR/graphite-revoked"
  [[ " ${pkgs[*]} " == *" graphite-keyring "* ]] || pkgs+=(graphite-keyring)
fi
for p in "${pkgs[@]}"; do
  (cd "$WORK/graphite/pkgs/$p" && run env GRAPHITE_SRC="$WORK/graphite" SRCDEST="$SRCDEST" PKGDEST="$WORK/pkgs" GRAPHITE_KEYRING_DIR="$WORK/keyring" makepkg -f --nodeps --noconfirm >/dev/null)
done
rm -f "$REPO_OUT"/*.pkg.tar.* "$REPO_OUT"/graphite.* "$REPO_OUT"/graphite.pub "$REPO_OUT"/graphite.fpr
cp "$WORK"/pkgs/*.pkg.tar.zst "$REPO_OUT/"
if [[ -n ${GRAPHITE_SIGN_KEY:-} ]]; then
  for f in "$REPO_OUT"/*.pkg.tar.zst; do gpg --batch --yes --local-user "$GRAPHITE_SIGN_KEY" --detach-sign "$f"; done
  repo-add -q --sign --key "$GRAPHITE_SIGN_KEY" --verify "$REPO_OUT/graphite.db.tar.zst" "$REPO_OUT"/*.pkg.tar.zst
  gpg --batch --yes --armor --export "$GRAPHITE_SIGN_KEY" > "$REPO_OUT/graphite.pub"
  gpg --batch --with-colons --fingerprint "$GRAPHITE_SIGN_KEY" | awk -F: '/^fpr/{print $10; exit}' > "$REPO_OUT/graphite.fpr"
  # pacman downloads <repo>.db; keep plain-name copies (static hosting has no symlinks)
  for f in db db.sig files files.sig; do [[ -L $REPO_OUT/graphite.$f ]] && cp --remove-destination "$(readlink -f "$REPO_OUT/graphite.$f")" "$REPO_OUT/graphite.$f" || true; done
else
  repo-add -q "$REPO_OUT/graphite.db.tar.zst" "$REPO_OUT"/*.pkg.tar.zst
  # explicit developer exception: installers refuse an unsigned repo without this marker
  # (graphite-iso-install / install.sh then use SigLevel Optional TrustAll + a DEV BUILD warning)
  echo "UNSIGNED developer test build (no GRAPHITE_SIGN_KEY); never publish or release this repo" > "$REPO_OUT/graphite.unsigned"
fi
ls -1 "$REPO_OUT"
