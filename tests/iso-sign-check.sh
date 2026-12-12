#!/bin/bash
# ISO checksum signing check (no VM, no container, no real key). Uses throwaway GPG keys:
# tools/sign-checksums.sh signs, tools/verify-iso.sh verifies; tampering, a wrong key and a wrong
# fingerprint must all be rejected. Also pins the build.sh / workflow wiring.
# shellcheck disable=SC2034  # variables are read inside check() strings (eval)
set -u
R=$(cd "$(dirname "$0")/.." && pwd); ok=0; fails=0
pass() { echo "ok   $1"; ok=$((ok+1)); }
fail() { echo "FAIL $1"; fails=$((fails+1)); }
check() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }
command -v gpg >/dev/null || { echo "skip: gpg not installed"; exit 0; }

T=$(mktemp -d); chmod 700 "$T"; trap 'rm -rf "$T"' EXIT
mkkey() { GNUPGHOME=$1 gpg --batch --passphrase '' --quick-gen-key "Graphite Test $2 <test@graphite.invalid>" ed25519 sign never >/dev/null 2>&1
          GNUPGHOME=$1 gpg --with-colons --list-keys 2>/dev/null | awk -F: '/^fpr/{print $10; exit}'; }
mkdir -m700 "$T/g1" "$T/g2"; K1=$(mkkey "$T/g1" one); K2=$(mkkey "$T/g2" two)
GNUPGHOME=$T/g1 gpg --batch --armor --export "$K1" > "$T/one.pub"; GNUPGHOME=$T/g2 gpg --batch --armor --export "$K2" > "$T/two.pub"
check "throwaway keys were generated" '[ ${#K1} = 40 ] && [ ${#K2} = 40 ] && [ "$K1" != "$K2" ]'

mk() {   # fresh release directory D with a fake ISO and its checksum file
  D=$T/rel; rm -rf "$D"; mkdir "$D"; head -c 200000 /dev/urandom > "$D/graphite-test-x86_64.iso"
  (cd "$D" && sha256sum graphite-test-x86_64.iso > graphite-test-x86_64.iso.sha256)
}
V() { bash "$R/tools/verify-iso.sh" "$@" 2>&1; }

mk
OUT=$(GNUPGHOME=$T/g1 GRAPHITE_SIGN_KEY=$K1 bash "$R/tools/sign-checksums.sh" "$D/graphite-test-x86_64.iso.sha256" 2>&1); RC=$?
check "sign-checksums signs the checksum file (.asc written)" '[ $RC = 0 ] && [ -s "$D/graphite-test-x86_64.iso.sha256.asc" ] && grep -q "BEGIN PGP SIGNATURE" "$D/graphite-test-x86_64.iso.sha256.asc"'
check "sign-checksums output names the key fingerprint and no key material" 'grep -q "$K1" <<<"$OUT" && ! grep -q "PRIVATE KEY" <<<"$OUT"'
OUT=$(V --key "$T/one.pub" --fpr "$K1" "$D/graphite-test-x86_64.iso.sha256" "$D/graphite-test-x86_64.iso"); RC=$?
check "verify-iso accepts the signed ISO" '[ $RC = 0 ] && grep -q "^VERIFIED" <<<"$OUT"'
OUT=$(V --key "$T/one.pub" "$D/graphite-test-x86_64.iso.sha256" "$D/graphite-test-x86_64.iso"); RC=$?
check "verify-iso rejects a key that is not the built-in release fingerprint (ABF3C3CE...)" '[ $RC != 0 ] && grep -q "expected fingerprint ABF3C3CE7BF91BD33A68DF00B636FD2EE2B1C39E" <<<"$OUT"'

printf 'x' >> "$D/graphite-test-x86_64.iso"
OUT=$(V --key "$T/one.pub" --fpr "$K1" "$D/graphite-test-x86_64.iso.sha256" "$D/graphite-test-x86_64.iso"); RC=$?
check "tampered ISO is rejected" '[ $RC != 0 ] && grep -q "does not match" <<<"$OUT" && ! grep -q "^VERIFIED" <<<"$OUT"'

mk; GNUPGHOME=$T/g1 GRAPHITE_SIGN_KEY=$K1 bash "$R/tools/sign-checksums.sh" "$D/graphite-test-x86_64.iso.sha256" >/dev/null
sed -i 's/^./0/' "$D/graphite-test-x86_64.iso.sha256"
OUT=$(V --key "$T/one.pub" --fpr "$K1" "$D/graphite-test-x86_64.iso.sha256" "$D/graphite-test-x86_64.iso"); RC=$?
check "tampered checksum file is rejected (signature no longer matches)" '[ $RC != 0 ] && grep -q "bad signature" <<<"$OUT"'

mk; GNUPGHOME=$T/g2 GRAPHITE_SIGN_KEY=$K2 bash "$R/tools/sign-checksums.sh" "$D/graphite-test-x86_64.iso.sha256" >/dev/null
OUT=$(V --key "$T/one.pub" --fpr "$K1" "$D/graphite-test-x86_64.iso.sha256" "$D/graphite-test-x86_64.iso"); RC=$?
check "signature from a different key is rejected" '[ $RC != 0 ] && ! grep -q "^VERIFIED" <<<"$OUT"'
OUT=$(V --key "$T/two.pub" --fpr "$K1" "$D/graphite-test-x86_64.iso.sha256" "$D/graphite-test-x86_64.iso"); RC=$?
check "key file with the wrong fingerprint is rejected even if it made the signature" '[ $RC != 0 ] && grep -q "expected fingerprint" <<<"$OUT"'

mk
OUT=$(V --key "$T/one.pub" --fpr "$K1" "$D/graphite-test-x86_64.iso.sha256" "$D/graphite-test-x86_64.iso"); RC=$?
check "missing signature file is rejected" '[ $RC != 0 ] && ! grep -q "^VERIFIED" <<<"$OUT"'

mk; GNUPGHOME=$T/g1 GRAPHITE_SIGN_KEY=$K1 bash "$R/tools/sign-checksums.sh" "$D/graphite-test-x86_64.iso.sha256" >/dev/null
cp "$D/graphite-test-x86_64.iso" "$D/other.iso"
OUT=$(V --key "$T/one.pub" --fpr "$K1" "$D/graphite-test-x86_64.iso.sha256" "$D/other.iso"); RC=$?
check "an ISO that is not in the signed checksum file is rejected" '[ $RC != 0 ] && grep -q "no checksum line" <<<"$OUT"'

OUT=$(GNUPGHOME=$T/g1 GRAPHITE_SIGN_KEY='' bash "$R/tools/sign-checksums.sh" "$D/graphite-test-x86_64.iso.sha256" 2>&1); RC=$?
check "sign-checksums refuses to run without GRAPHITE_SIGN_KEY" '[ $RC != 0 ] && grep -q "GRAPHITE_SIGN_KEY" <<<"$OUT"'

# CI-style multi-line SHA256SUMS (ISO + packages) also verifies
mk; (cd "$D" && echo "dummy" > graphite-config.pkg && sha256sum graphite-test-x86_64.iso graphite-config.pkg > SHA256SUMS)
GNUPGHOME=$T/g1 GRAPHITE_SIGN_KEY=$K1 bash "$R/tools/sign-checksums.sh" "$D/SHA256SUMS" >/dev/null
OUT=$(V --key "$T/one.pub" --fpr "$K1" "$D/SHA256SUMS" "$D/graphite-test-x86_64.iso"); RC=$?
check "a multi-line SHA256SUMS (as the CI build writes) verifies" '[ $RC = 0 ] && grep -q "^VERIFIED" <<<"$OUT"'

# wiring
check "build.sh signs the checksum file only when GRAPHITE_SIGN_KEY is set" 'grep -q -A3 "if \[ -n \"\$GRAPHITE_SIGN_KEY\" \]; then" "$R/build.sh" && grep -q "tools/sign-checksums.sh \"\$OUT/" "$R/build.sh"'
check "build.sh and the tools pass bash -n" 'bash -n "$R/build.sh" && bash -n "$R/tools/sign-checksums.sh" && bash -n "$R/tools/verify-iso.sh"'
check "docs state the release fingerprint, matching verify-iso.sh" 'grep -q "ABF3 C3CE 7BF9 1BD3 3A68  DF00 B636 FD2E E2B1 C39E" "$R/docs/verify-iso.md" && grep -q "^EXPECT=ABF3C3CE7BF91BD33A68DF00B636FD2EE2B1C39E" "$R/tools/verify-iso.sh"'
OUT=$(cd "$T" && env -u GRAPHITE_SIGN_KEY bash "$R/build.sh" --release 2>&1); RC=$?
check "build.sh --release refuses an unsigned build (no GRAPHITE_SIGN_KEY) before doing any work" '[ $RC = 1 ] && grep -q "refusing an unsigned build" <<<"$OUT"'
OUT=$(cd "$T" && GRAPHITE_SIGN_KEY=$K1 GRAPHITE_SNAPSHOT=live bash "$R/build.sh" --release 2>&1); RC=$?
check "build.sh --release refuses an unpinned (live mirror) package snapshot even when signing" '[ $RC = 1 ] && grep -q "refusing GRAPHITE_SNAPSHOT=live" <<<"$OUT"'
check "a plain unsigned build prints the TEST BUILD note, and docs mention --release" 'grep -q "unsigned TEST BUILD" "$R/build.sh" && grep -q -- "--release" "$R/docs/verify-iso.md"'
W=$R/.github/workflows/build-iso.yml
check "build-iso.yml is still manual-only (workflow_dispatch) with no secrets" 'grep -q "^  workflow_dispatch:" "$W" && ! grep -qE "^  (push|pull_request|schedule):" "$W" && ! grep -q "secrets\." "$W"'
check "no private key material or key files are committed" '! git -C "$R" ls-files | grep -E "(secring|\.key$|private)" | grep -q .'

echo "iso-sign-check ok=$ok fails=$fails"; exit $((fails>0))
