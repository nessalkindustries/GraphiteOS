#!/usr/bin/env bash
# Promote the [nessalk] testing channel to stable: copy the already-signed files from
# repo/testing/x86_64 to repo/x86_64 unchanged (nothing is rebuilt or re-signed).
# Run it only after the testing repo passed the test you chose for it (docs/updates.md).
# Dry run by default; uploads only with --yes. Same R2 environment as tools/publish-repo.sh
# (never printed); NESSALK_PUBLISH_ROOT swaps the R2 bucket for a local dir in box tests.
#   tools/promote-repo.sh [--yes] [--allow-key-change]
# It downloads testing to a temp dir, then hands it to publish-repo.sh, which verifies every
# signature against the exported key and uploads packages first, database last.
set -euo pipefail
cd "$(dirname "$0")/.."
YES=0; KEYCHANGE=0
for a in "$@"; do case $a in --yes) YES=1 ;; --allow-key-change) KEYCHANGE=1 ;; *) echo "unknown option $a" >&2; exit 1 ;; esac; done
die() { echo "promote-repo: $*" >&2; exit 1; }
command -v rclone >/dev/null || die "needs rclone"
if [[ -n ${NESSALK_PUBLISH_ROOT:-} ]]; then
  ROOT=$NESSALK_PUBLISH_ROOT
else
  for v in R2_ACCOUNT_ID R2_BUCKET R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY; do [[ -n ${!v:-} ]] || die "$v not set"; done
  export RCLONE_CONFIG_R2_TYPE=s3 RCLONE_CONFIG_R2_PROVIDER=Cloudflare \
    RCLONE_CONFIG_R2_ACCESS_KEY_ID="$R2_ACCESS_KEY_ID" RCLONE_CONFIG_R2_SECRET_ACCESS_KEY="$R2_SECRET_ACCESS_KEY" \
    RCLONE_CONFIG_R2_ENDPOINT="https://$R2_ACCOUNT_ID.r2.cloudflarestorage.com"
  ROOT="r2:$R2_BUCKET"
fi
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
rclone copy --checksum "$ROOT/repo/testing/x86_64" "$T/testing"
[[ -f $T/testing/nessalk.db ]] || die "nothing to promote: $ROOT/repo/testing/x86_64 has no nessalk.db"
# a different signing key on stable is a key rotation (docs/key-rotation.md), not a promote
rclone copy --checksum --include 'nessalk.fpr' "$ROOT/repo/x86_64" "$T/stable" 2>/dev/null || true
if [[ -f $T/stable/nessalk.fpr && -f $T/testing/nessalk.fpr ]] && ! cmp -s "$T/stable/nessalk.fpr" "$T/testing/nessalk.fpr"; then
  ((KEYCHANGE)) || die "testing is signed with a different key than stable; follow docs/key-rotation.md, or pass --allow-key-change"
fi
args=("$T/testing" --channel stable); ((YES)) && args+=(--yes)
NESSALK_PUBLISH_ROOT=$ROOT tools/publish-repo.sh "${args[@]}"
