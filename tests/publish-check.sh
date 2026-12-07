#!/usr/bin/env bash
# Box test for tools/publish-repo.sh, tools/promote-repo.sh and tools/record-tested.sh.
# Uses a throwaway key and a LOCAL directory in place of the R2 bucket (GRAPHITE_PUBLISH_ROOT):
# no network, no R2 credentials, no VM. Needs gpg and rclone.
# Usage: tests/publish-check.sh
# shellcheck disable=SC2015  # ok/bad one-liners, like the other tests
set -euo pipefail
cd "$(dirname "$0")/.."
fails=0
ok()  { echo "PUBLISH: ok   $*"; }
bad() { echo "PUBLISH: FAIL $*"; fails=$((fails+1)); }
for c in gpg rclone git; do command -v "$c" >/dev/null || { echo "need $c"; exit 1; }; done

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
unset R2_ACCOUNT_ID R2_BUCKET R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY   # prove no R2 is needed
export GNUPGHOME=$T/gnupg; mkdir -m700 "$GNUPGHOME"
export RCLONE_CONFIG=$T/rclone.conf

# mkrepo DIR UID TAG: a tiny signed repo shaped like tools/build-repo.sh output (the scripts
# only check signatures, never the pacman database format)
mkrepo() {
  local d=$1 uid=$2 tag=$3 fpr
  mkdir -p "$d"
  gpg --batch --passphrase '' --quick-gen-key "$uid <$uid@graphite.invalid>" ed25519 sign never 2>/dev/null
  fpr=$(gpg --with-colons --list-keys "$uid" 2>/dev/null | awk -F: '/^fpr/{print $10; exit}')
  printf 'package %s\n' "$tag" > "$d/graphite-config-0.3.0-1-any.pkg.tar.zst"
  printf 'db %s\n' "$tag" > "$d/graphite.db"
  cp "$d/graphite.db" "$d/graphite.db.tar.zst"; cp "$d/graphite.db" "$d/graphite.files"
  for f in "$d"/*; do gpg --batch --yes --local-user "$fpr" --detach-sign --output "$f.sig" "$f" 2>/dev/null; done
  gpg --export "$fpr" > "$d/graphite.pub"; echo "$fpr" > "$d/graphite.fpr"
}
mkrepo "$T/repoA" testkeyA one
mkrepo "$T/repoB" testkeyB two
ROOT=$T/bucket; export GRAPHITE_PUBLISH_ROOT=$ROOT
TEST=$ROOT/repo/testing/x86_64; STABLE=$ROOT/repo/x86_64
same() { diff -r "$1" "$2" >/dev/null; }
fails_with() { ! "$@" >/dev/null 2>&1; }

# 1. the default channel stays stable, a dry run writes nothing
tools/publish-repo.sh "$T/repoA" >/dev/null 2>&1 && [[ ! -e $ROOT ]] && ok "dry run writes nothing" || bad "dry run wrote files"
tools/publish-repo.sh "$T/repoA" --yes >/dev/null 2>&1 && same "$T/repoA" "$STABLE" && [[ ! -e $TEST ]] && ok "default channel publishes to repo/x86_64 only" || bad "default channel"
rm -rf "$ROOT"

# 2. testing publish goes to repo/testing/x86_64 and leaves stable alone
tools/publish-repo.sh "$T/repoA" --channel testing --yes >/dev/null 2>&1 && same "$T/repoA" "$TEST" && [[ ! -e $STABLE ]] && ok "--channel testing publishes to repo/testing/x86_64 only" || bad "testing publish"

# 3. promote: dry run changes nothing, then --yes copies the signed files unchanged
tools/promote-repo.sh >/dev/null 2>&1 && [[ ! -e $STABLE ]] && ok "promote dry run writes nothing" || bad "promote dry run wrote files"
tools/promote-repo.sh --yes >/dev/null 2>&1 && same "$TEST" "$STABLE" && ok "promote copies testing to stable byte for byte" || bad "promote copy differs"
mapfile -t sigs < <(cd "$STABLE" && ls ./*.sig)
for s in "${sigs[@]}"; do cmp -s "$TEST/$s" "$STABLE/$s" || bad "signature $s changed"; done
ok "signatures unchanged (${#sigs[@]} files)"

# 4. a newer testing build promotes over the old stable; the database is the last upload
cp -a "$T/repoA" "$T/repoA2"
printf 'package newer\n' > "$T/repoA2/graphite-config-0.3.0-2-any.pkg.tar.zst"
gpg --batch --yes --local-user "$(cat "$T/repoA/graphite.fpr")" --detach-sign --output "$T/repoA2/graphite-config-0.3.0-2-any.pkg.tar.zst.sig" "$T/repoA2/graphite-config-0.3.0-2-any.pkg.tar.zst" 2>/dev/null
tools/publish-repo.sh "$T/repoA2" --channel testing --yes >/dev/null 2>&1
tools/promote-repo.sh --yes >/dev/null 2>&1 && [[ -f $STABLE/graphite-config-0.3.0-2-any.pkg.tar.zst ]] && [[ -f $STABLE/graphite-config-0.3.0-1-any.pkg.tar.zst ]] && ok "newer testing package promoted; the older one stays for cached dbs" || bad "second promote"

# 5. refusals
cp -a "$T/repoA" "$T/tampered"; echo x >> "$T/tampered/graphite-config-0.3.0-1-any.pkg.tar.zst"
fails_with tools/publish-repo.sh "$T/tampered" --channel testing --yes && ok "tampered package rejected" || bad "tampered package accepted"
fails_with tools/publish-repo.sh "$T/repoA" --channel beta && ok "unknown channel rejected" || bad "unknown channel accepted"
rm -rf "$TEST"; tools/publish-repo.sh "$T/repoB" --channel testing --yes >/dev/null 2>&1
fails_with tools/promote-repo.sh --yes && ok "promote refuses a different signing key" || bad "key change promoted"
tools/promote-repo.sh --yes --allow-key-change >/dev/null 2>&1 && same "$T/repoB" "$TEST" && cmp -s "$STABLE/graphite.fpr" "$T/repoB/graphite.fpr" && ok "--allow-key-change promotes a rotated key" || bad "--allow-key-change"
rm -rf "$ROOT"; mkdir -p "$ROOT"
fails_with tools/promote-repo.sh --yes && ok "promote with an empty testing channel fails" || bad "empty testing promoted"

# 6. last-tested record (in a scratch git repo so the real docs file is untouched)
R=$T/rec; mkdir -p "$R/tools" "$R/docs"; cp tools/record-tested.sh "$R/tools/"; cp build.sh "$R/"
( cd "$R" && git init -q && git config user.email t@t && git config user.name t && git add -A && git commit -qm init
  tools/record-tested.sh quick --checks core,desktop,update --iso graphite-test.iso --note 'a|b' >/dev/null )
row=$(tail -1 "$R/docs/last-tested.md")
[[ $row == "| $(date +%F) | $(git -C "$R" rev-parse --short HEAD) | quick | core,desktop,update | graphite-test.iso | 2026/11/06 | yes | a/b |" ]] && ok "last-tested row has date, commit, profile, snapshot, update flag" || bad "row: $row"
( cd "$R" && fails_with tools/record-tested.sh nonsense ) && ok "record-tested rejects an unknown profile" || bad "record-tested accepted a bad profile"
echo dirty >> "$R/build.sh"; ( cd "$R" && fails_with tools/record-tested.sh desktop ) && ok "record-tested refuses a dirty tree" || bad "record-tested accepted a dirty tree"

# 7. secrets are never echoed
if grep -n 'echo.*SECRET\|printf.*SECRET\|set -x' tools/publish-repo.sh tools/promote-repo.sh | grep -q .; then bad "script may print secrets"; else ok "scripts never print R2 secrets"; fi

echo "PUBLISH: $((fails)) failure(s)"
exit "$fails"
