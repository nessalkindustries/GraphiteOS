#!/bin/bash
# tools/arch-chroot-build.sh check (no VM). Static checks always run; the real makepkg build runs
# only if the Arch chroot was set up (tools/arch-chroot-build.sh setup) and sudo -n works,
# otherwise it is reported as "skip" (not as a pass).
# shellcheck disable=SC2034  # variables are read inside check() strings (eval)
set -u
R=$(cd "$(dirname "$0")/.." && pwd); ok=0; fails=0; skips=0
pass() { echo "ok   $1"; ok=$((ok+1)); }
fail() { echo "FAIL $1"; fails=$((fails+1)); }
check() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }
T=$R/tools/arch-chroot-build.sh

check "arch-chroot-build.sh and build-repo.sh pass bash -n" 'bash -n "$T" && bash -n "$R/tools/build-repo.sh"'
check "help works without root or a chroot" 'bash "$T" --help | grep -q "setup"'
check "unknown command is rejected" '! bash "$T" bogus >/dev/null 2>&1'
check "build refuses to run before setup" 'GRAPHITE_CHROOT=$(mktemp -d) bash "$T" build 2>&1 | grep -q "run .* setup"'
check "chroot uses a private mount namespace (host mounts never persist)" 'grep -q "unshare --mount --pid --fork --propagation private" "$T"'
check "build-repo.sh honours GRAPHITE_PKGS" 'grep -q "GRAPHITE_PKGS" "$R/tools/build-repo.sh"'
check "builds are unsigned: the tool never references GNUPGHOME or a signing key" '! grep -qE "GNUPGHOME|GRAPHITE_SIGN_KEY|gpg " "$T"'

CH=${GRAPHITE_CHROOT:-/workspace/archroot-build}
if [ -x "$CH/root.x86_64/usr/bin/makepkg" ] && sudo -n true 2>/dev/null; then
  O1=$(mktemp -d); O2=$(mktemp -d); trap 'rm -rf "$O1" "$O2"' EXIT
  pv=$(sed -n 's/^pkgver=//p' "$R/graphite/pkgs/graphite-config/PKGBUILD"); pr=$(sed -n 's/^pkgrel=//p' "$R/graphite/pkgs/graphite-config/PKGBUILD")
  (cd "$R" && GRAPHITE_PKGS=graphite-config GRAPHITE_CHROOT=$CH bash "$T" build "$O1" >/dev/null 2>&1); RC=$?
  PKG=$O1/graphite-config-$pv-$pr-any.pkg.tar.zst
  check "real makepkg build: graphite-config-$pv-$pr is produced (GRAPHITE_PKGS selects only it)" '[ $RC = 0 ] && [ -s "$PKG" ] && [ "$(ls "$O1"/*.pkg.tar.zst | wc -l)" = 1 ]'
  check "built package has the expected .PKGINFO and files" 'tar --zstd -xOf "$PKG" .PKGINFO | grep -q "^pkgname = graphite-config" && tar --zstd -tf "$PKG" | grep -q "^usr/share/graphite/bin/graphite$"'
  check "built repo db lists the package" 'tar --zstd -tf "$O1/graphite.db.tar.zst" | grep -q "^graphite-config-$pv-$pr/"'
  (cd "$R" && GRAPHITE_PKGS=graphite-config GRAPHITE_CHROOT=$CH bash "$T" build "$O2" >/dev/null 2>&1)
  check "second build is byte-identical (reproducible)" 'cmp -s "$PKG" "$O2/graphite-config-$pv-$pr-any.pkg.tar.zst"'
else
  echo "skip real makepkg build (no Arch chroot at $CH, or sudo -n unavailable): run tools/arch-chroot-build.sh setup"; skips=1
fi
echo "chroot-build-check ok=$ok fails=$fails skipped_integration=$skips"; exit $((fails>0))
