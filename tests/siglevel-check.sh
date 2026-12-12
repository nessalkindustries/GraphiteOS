#!/bin/bash
# shellcheck disable=SC2034  # OUT/RC are read inside check() strings (eval)
# [graphite] signature enforcement (no VM, no root). An unsigned local repo used to be trusted
# silently (SigLevel Optional TrustAll) by graphite-iso-install and install.sh. Now a repo must be
# signed (graphite.pub + graphite.fpr -> SigLevel Required) or carry the explicit developer
# exception (graphite.unsigned marker from tools/build-repo.sh, or GRAPHITE_ALLOW_UNSIGNED_REPO=1).
set -u
R=$(cd "$(dirname "$0")/.." && pwd); ok=0; fails=0
pass() { echo "ok   $1"; ok=$((ok+1)); }
fail() { echo "FAIL $1"; fails=$((fails+1)); }
check() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }
S=$R/graphite/bin/graphite-iso-install
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; mkdir -p "$T/bin" "$T/signed" "$T/unsigned" "$T/marked" "$T/nofpr"
for d in signed unsigned marked nofpr; do : > "$T/$d/graphite.db"; done
echo KEY > "$T/signed/graphite.pub"; echo ABCDEF > "$T/signed/graphite.fpr"
echo KEY > "$T/nofpr/graphite.pub"; : > "$T/marked/graphite.unsigned"

extract() { awk -v f="$1" '$0 ~ "^"f"\\(\\) \\{" {p=1} p {print} p && /^}/ {exit}' "$2"; }
extract repo_siglevel "$S" > "$T/iso.sh"
check "graphite-iso-install defines repo_siglevel" 'grep -q "^repo_siglevel() {" "$T/iso.sh"'
for impl in iso helpers; do
  if [ $impl = iso ]; then F="source $T/iso.sh; repo_siglevel"; else F="source $R/graphite/install/helpers.sh; graphite_repo_siglevel"; fi
  sl() { OUT=$(env GRAPHITE_ALLOW_UNSIGNED_REPO="${2:-0}" bash -c "$F \"\$1\"" _ "$1" 2>"$T/err"); RC=$?; ERR=$(cat "$T/err"); }
  sl "$T/signed";   check "$impl: signed repo -> Required" '[ $RC = 0 ] && [ "$OUT" = Required ]'
  sl "$T/unsigned"; check "$impl: unsigned repo without the exception is refused" '[ $RC != 0 ] && [ -z "$OUT" ] && grep -q "refusing to install unverified packages" <<<"$ERR"'
  sl "$T/nofpr";    check "$impl: key without fingerprint is refused" '[ $RC != 0 ]'
  sl "$T/marked";   check "$impl: graphite.unsigned marker -> Optional TrustAll with a warning" '[ $RC = 0 ] && [ "$OUT" = "Optional TrustAll" ] && grep -q "UNSIGNED" <<<"$ERR"'
  sl "$T/unsigned" 1; check "$impl: GRAPHITE_ALLOW_UNSIGNED_REPO=1 -> Optional TrustAll" '[ $RC = 0 ] && [ "$OUT" = "Optional TrustAll" ]'
done
check "iso-install decides the SigLevel before partitioning" '[ "$(grep -n "GRAPHITE_SIGLEVEL=\$(repo_siglevel" "$S" | cut -d: -f1)" -lt "$(grep -n "step \"Partitioning" "$S" | cut -d: -f1)" ]'
check "iso-install marks an unsigned target pacman.conf as DEV BUILD" 'grep -q "DEV BUILD: \[graphite\] is an UNSIGNED" "$S"'
check "build-repo.sh writes graphite.unsigned only for unsigned builds" 'grep -q "graphite.unsigned" "$R/tools/build-repo.sh"'
check "publish-repo.sh refuses a repo marked unsigned" 'grep -q "graphite.unsigned" "$R/tools/publish-repo.sh"'

# preflight.sh (install.sh on an existing Arch system) against a temp pacman.conf + stub pacman-key
printf '#!/bin/sh\necho "pacman-key $*" >> "$STUB_LOG"\n' > "$T/bin/pacman-key"; chmod +x "$T/bin/pacman-key"; : > "$T/arch-release"
pf() {  # pf <repo> [allow]  -> RC OUT CONF LOG
  printf '[options]\n[multilib]\nInclude = x\n' > "$T/pacman.conf"; : > "$T/log"
  OUT=$(PATH="$T/bin:$PATH" STUB_LOG="$T/log" GRAPHITE_PACMAN_CONF="$T/pacman.conf" GRAPHITE_ARCH_RELEASE="$T/arch-release" \
    GRAPHITE_ALLOW_UNSIGNED_REPO="${2:-0}" TARGET_HOME="$T" TARGET_USER=nobody PACKAGES=1 REPO="$1" \
    bash -c 'source "$1/graphite/install/helpers.sh"; source "$1/graphite/install/preflight.sh"' _ "$R" 2>&1); RC=$?
  CONF=$(cat "$T/pacman.conf"); LOG=$(cat "$T/log")
}
pf "$T/unsigned"; check "preflight: unsigned repo refused, pacman.conf untouched" '[ $RC != 0 ] && ! grep -q "^\[graphite\]" <<<"$CONF"'
pf "$T/signed";   check "preflight: signed repo -> SigLevel Required and its key locally signed" '[ $RC = 0 ] && grep -q "^SigLevel = Required" <<<"$CONF" && grep -q "lsign-key ABCDEF" <<<"$LOG"'
pf "$T/marked";   check "preflight: marked dev repo -> TrustAll with a DEV BUILD comment" '[ $RC = 0 ] && grep -q "^SigLevel = Optional TrustAll" <<<"$CONF" && grep -q "^# DEV BUILD" <<<"$CONF" && [ -z "$LOG" ]'
check "docs/package-repo.md documents the developer exception" 'grep -q GRAPHITE_ALLOW_UNSIGNED_REPO "$R/docs/package-repo.md" && grep -q graphite.unsigned "$R/docs/package-repo.md"'
echo "siglevel-check ok=$ok fails=$fails"; exit $((fails>0))
