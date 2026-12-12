#!/usr/bin/env bash
# Verify a downloaded Graphite ISO: (1) the public key has the fingerprint you expect,
# (2) the checksum file's detached signature is valid for that key, (3) the ISO matches the checksum.
#   tools/verify-iso.sh --key graphite.pub graphite-2026.12.01-x86_64.iso.sha256 graphite-2026.12.01-x86_64.iso
# The signature must be next to the checksum file as <checksum file>.asc. Docs: docs/verify-iso.md.
# --fpr FPR overrides the expected fingerprint (default: the Graphite release key below).
set -euo pipefail
EXPECT=ABF3C3CE7BF91BD33A68DF00B636FD2EE2B1C39E
KEYFILE=""
while (($#)); do case $1 in
  --key) KEYFILE=${2:?}; shift 2 ;;
  --fpr) EXPECT=${2:?}; shift 2 ;;
  -h|--help) sed -n '2,7p' "$0"; exit 0 ;;
  *) break ;;
esac; done
(($# == 2)) || { echo "usage: verify-iso.sh --key graphite.pub [--fpr FPR] CHECKSUM_FILE ISO" >&2; exit 2; }
SUMS=$1; ISO=$2; EXPECT=${EXPECT//[[:space:]]/}; EXPECT=${EXPECT^^}
[[ -n $KEYFILE && -f $KEYFILE ]] || { echo "FAIL: give the public key with --key FILE" >&2; exit 2; }
[[ -f $SUMS && -f $SUMS.asc ]] || { echo "FAIL: need $SUMS and $SUMS.asc" >&2; exit 2; }
[[ -f $ISO ]] || { echo "FAIL: $ISO not found" >&2; exit 2; }
H=$(mktemp -d); chmod 700 "$H"; trap 'rm -rf "$H"' EXIT
gpg --homedir "$H" --batch --quiet --import "$KEYFILE" 2>/dev/null || { echo "FAIL: cannot read the key file"; exit 1; }
fprs=$(gpg --homedir "$H" --batch --with-colons --list-keys | awk -F: '/^fpr/{print toupper($10)}')
[[ -n $fprs ]] || { echo "FAIL: no key found in $KEYFILE"; exit 1; }
grep -qx "$EXPECT" <<<"$fprs" || { echo "FAIL: the key file does not contain the expected fingerprint $EXPECT (found: $(tr '\n' ' ' <<<"$fprs"))"; exit 1; }
echo "ok   key fingerprint $EXPECT"
# the signature must come from the primary key or a signing subkey of EXPECT, nothing else
status=$(gpg --homedir "$H" --batch --status-fd 1 --verify "$SUMS.asc" "$SUMS" 2>/dev/null) || { echo "FAIL: bad signature on $SUMS"; exit 1; }
grep -q '^\[GNUPG:\] VALIDSIG ' <<<"$status" || { echo "FAIL: no valid signature on $SUMS"; exit 1; }
primary=$(awk '/^\[GNUPG:\] VALIDSIG /{print toupper($12); exit}' <<<"$status")
[[ $primary == "$EXPECT" ]] || { echo "FAIL: signed by $primary, not by $EXPECT"; exit 1; }
echo "ok   signature on $SUMS is valid"
name=$(basename "$ISO")
grep -qE "^[0-9a-f]{64}[ *]+(\./)?$name\$" "$SUMS" || { echo "FAIL: $SUMS has no checksum line for $name"; exit 1; }
want=$(awk -v n="$name" '{f=$2; sub(/^\*/,"",f); sub(/^\.\//,"",f); if (f==n) {print $1; exit}}' "$SUMS")
got=$(sha256sum "$ISO" | cut -d' ' -f1)
[[ $got == "$want" ]] || { echo "FAIL: $name does not match its signed checksum (got $got, expected $want)"; exit 1; }
echo "ok   $name matches the signed SHA-256 $want"
echo "VERIFIED"
