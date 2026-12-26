#!/usr/bin/env bash
# Build the local [nessalk] overlay repo (nessalk-config + meta-packages)
# into ${REPO_OUT:-out/nessalk-repo}. Needs Arch (makepkg/repo-add); as root it
# builds as an unprivileged 'builder' user (makepkg refuses to run as root).
#   tools/build-repo.sh              # on Arch
#   tools/build-repo.sh --container  # anywhere with podman/docker
# NESSALK_SIGN_KEY=<gpg key id>: detach-sign every package, sign the repo db
# (repo-add --sign --verify) and export the public key as nessalk.pub.
set -euo pipefail
cd "$(dirname "$0")/.."
REPO_OUT=${REPO_OUT:-$PWD/out/nessalk-repo}
NESSALK_IMAGE=${NESSALK_IMAGE:-docker.io/archlinux/archlinux@sha256:ef1b2d7b71ac9f1f5fe78b5ae66c3b3fa8f6f2a4486620233b7ed31b1d0c3aaf}
if [[ ${1:-} == --container ]]; then
  ENG=$(command -v podman || command -v docker) || { echo "need podman or docker" >&2; exit 1; }
  mkdir -p "$REPO_OUT"; SRCCACHE=${NESSALK_SRCDEST:-$PWD/out/srcdest}; mkdir -p "$SRCCACHE"
  exec sudo "$ENG" run --rm --pids-limit=-1 --network host -v "$PWD":/src:ro -v "$REPO_OUT":/repo -v "$SRCCACHE":/srcdest -e NESSALK_SRCDEST=/srcdest \
    -e NESSALK_SIGN_KEY="${NESSALK_SIGN_KEY:-}" -e SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-}" -e NESSALK_PKGREL_BUMP="${NESSALK_PKGREL_BUMP:-}" ${NESSALK_SIGN_KEY:+-v ${GNUPGHOME:-$HOME/.gnupg}:/root/.gnupg} "$NESSALK_IMAGE" \
    bash -c "pacman -Sy --noconfirm --needed base-devel >/dev/null && REPO_OUT=/repo /src/tools/build-repo.sh"
fi
command -v makepkg >/dev/null || { echo "makepkg not found (use --container)" >&2; exit 1; }
# fixed build path: makepkg records it in .BUILDINFO, so a random path breaks reproducibility
WORK=${NESSALK_REPO_WORK:-/tmp/nessalk-repo-build}; rm -rf "$WORK"; mkdir -p "$WORK"; trap 'rm -rf "$WORK"' EXIT
cp -r nessalk "$WORK/nessalk"
mkdir -p "$REPO_OUT"
# makepkg download cache, kept between builds: nessalk-agent-model's GGUF is ~1.4 GB
SRCDEST=${NESSALK_SRCDEST:-$PWD/out/srcdest}; mkdir -p "$SRCDEST"
run() { if [[ $EUID -eq 0 ]]; then runuser -u builder -- "$@"; else "$@"; fi; }
if [[ $EUID -eq 0 ]]; then id builder >/dev/null 2>&1 || useradd -m builder; chown -R builder "$WORK" "$SRCDEST"; fi
# NESSALK_PKGREL_BUMP=N: append .N to every pkgrel (test builds of a "newer" repo: tests/qemu-install.py)
if [[ -n ${NESSALK_PKGREL_BUMP:-} ]]; then sed -i -E "s/^pkgrel=([0-9]+)$/pkgrel=\\1.$NESSALK_PKGREL_BUMP/" "$WORK"/nessalk/pkgs/*/PKGBUILD; fi
# NESSALK_PKGS="nessalk-config ...": build only these packages (default: all; the keyring is added only for the default set)
if [[ -n ${NESSALK_PKGS:-} ]]; then read -r -a pkgs <<<"$NESSALK_PKGS"
else pkgs=(nessalk-config nessalk-meta nessalk-themes nessalk-agent nessalk-agent-model nessalk-agent-voice-model); fi
if [[ -n ${NESSALK_SIGN_KEY:-} ]] && { [[ -z ${NESSALK_PKGS:-} ]] || [[ " ${NESSALK_PKGS} " == *" nessalk-keyring "* ]]; }; then
  # nessalk-keyring: the signing key + any extra public keys in keys/*.asc (rotation)
  KR="$WORK/keyring"; mkdir -p "$KR"
  { gpg --batch --armor --export "$NESSALK_SIGN_KEY"; cat keys/*.asc 2>/dev/null || true; } > "$KR/nessalk.asc"
  G=$(mktemp -d); gpg --homedir "$G" --batch --quiet --import "$KR/nessalk.asc" 2>/dev/null
  gpg --homedir "$G" --batch --export > "$KR/nessalk.gpg"
  gpg --homedir "$G" --batch --with-colons --list-keys | awk -F: '/^pub/{p=1;next} p&&/^fpr/{print $10":4:";p=0}' > "$KR/nessalk-trusted"
  rm -rf "$G"
  grep -v -e '^#' -e '^$' keys/revoked 2>/dev/null > "$KR/nessalk-revoked" || : > "$KR/nessalk-revoked"
  while IFS= read -r r; do sed -i "/^$r:/d" "$KR/nessalk-trusted"; done < "$KR/nessalk-revoked"
  [[ " ${pkgs[*]} " == *" nessalk-keyring "* ]] || pkgs+=(nessalk-keyring)
fi
for p in "${pkgs[@]}"; do
  (cd "$WORK/nessalk/pkgs/$p" && run env NESSALK_SRC="$WORK/nessalk" SRCDEST="$SRCDEST" PKGDEST="$WORK/pkgs" NESSALK_KEYRING_DIR="$WORK/keyring" makepkg -f --nodeps --noconfirm >/dev/null)
done
rm -f "$REPO_OUT"/*.pkg.tar.* "$REPO_OUT"/nessalk.* "$REPO_OUT"/nessalk.pub "$REPO_OUT"/nessalk.fpr
cp "$WORK"/pkgs/*.pkg.tar.zst "$REPO_OUT/"
if [[ -n ${NESSALK_SIGN_KEY:-} ]]; then
  for f in "$REPO_OUT"/*.pkg.tar.zst; do gpg --batch --yes --local-user "$NESSALK_SIGN_KEY" --detach-sign "$f"; done
  repo-add -q --sign --key "$NESSALK_SIGN_KEY" --verify "$REPO_OUT/nessalk.db.tar.zst" "$REPO_OUT"/*.pkg.tar.zst
  gpg --batch --yes --armor --export "$NESSALK_SIGN_KEY" > "$REPO_OUT/nessalk.pub"
  gpg --batch --with-colons --fingerprint "$NESSALK_SIGN_KEY" | awk -F: '/^fpr/{print $10; exit}' > "$REPO_OUT/nessalk.fpr"
  # pacman downloads <repo>.db; keep plain-name copies (static hosting has no symlinks)
  for f in db db.sig files files.sig; do [[ -L $REPO_OUT/nessalk.$f ]] && cp --remove-destination "$(readlink -f "$REPO_OUT/nessalk.$f")" "$REPO_OUT/nessalk.$f" || true; done
else
  repo-add -q "$REPO_OUT/nessalk.db.tar.zst" "$REPO_OUT"/*.pkg.tar.zst
  # explicit developer exception: installers refuse an unsigned repo without this marker
  # (nessalk-iso-install / install.sh then use SigLevel Optional TrustAll + a DEV BUILD warning)
  echo "UNSIGNED developer test build (no NESSALK_SIGN_KEY); never publish or release this repo" > "$REPO_OUT/nessalk.unsigned"
fi
ls -1 "$REPO_OUT"
