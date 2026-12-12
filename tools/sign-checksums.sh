#!/usr/bin/env bash
# Detach-sign checksum files with the Graphite repo signing key (same key flow as packages and the
# repo db: docs/package-repo.md). Writes FILE.asc (ASCII-armored detached signature) next to each
# FILE and verifies it against the exported public key before returning.
#   GRAPHITE_SIGN_KEY=<fingerprint> tools/sign-checksums.sh out/graphite-*.iso.sha256 [SHA256SUMS ...]
# GNUPGHOME selects the keyring (default ~/.gnupg). The key is only ever referenced by
# fingerprint/id; this script never prints key material. build.sh calls it when GRAPHITE_SIGN_KEY is set.
set -euo pipefail
KEY=${GRAPHITE_SIGN_KEY:-}
[[ -n $KEY ]] || { echo "sign-checksums: set GRAPHITE_SIGN_KEY to the signing key fingerprint" >&2; exit 1; }
(($#)) || { echo "usage: sign-checksums.sh FILE..." >&2; exit 1; }
fpr=$(gpg --batch --with-colons --fingerprint "$KEY" 2>/dev/null | awk -F: '/^fpr/{print $10; exit}')
[[ -n $fpr ]] || { echo "sign-checksums: key $KEY not found in the keyring (GNUPGHOME=${GNUPGHOME:-~/.gnupg})" >&2; exit 1; }
V=$(mktemp -d); chmod 700 "$V"; trap 'rm -rf "$V"' EXIT
gpg --batch --yes --armor --export "$fpr" | gpg --homedir "$V" --batch --quiet --import 2>/dev/null
for f in "$@"; do
  [[ -f $f ]] || { echo "sign-checksums: $f not found" >&2; exit 1; }
  rm -f "$f.asc"
  gpg --batch --yes --armor --local-user "$fpr" --detach-sign --output "$f.asc" "$f"
  gpg --homedir "$V" --batch --verify "$f.asc" "$f" 2>/dev/null || { rm -f "$f.asc"; echo "sign-checksums: verification of $f.asc failed" >&2; exit 1; }
  echo "signed $f -> $f.asc (key $fpr)"
done
