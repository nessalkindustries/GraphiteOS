#!/bin/bash
# tools/compare-isos.sh (milestone 3, release): two identical trees -> exit 0; a changed file, a
# mode change, an extra file and a changed symlink are each reported -> exit 1; bad usage -> 2.
# Uses --trees (no ISO needed); the ISO path is exercised when bsdtar/mksquashfs/xorriso exist.
set -u
cd "$(dirname "$0")/.." || exit 1
ok=0 fails=0; pass() { echo "ok   $1"; ok=$((ok+1)); }; fail() { echo "FAIL $1"; fails=$((fails+1)); }
C=tools/compare-isos.sh
[[ -x $C ]] && pass "compare-isos.sh exists and is executable" || { fail "no $C"; echo "compare-isos-check ok=$ok fails=$fails"; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mk() { mkdir -p "$1/etc" "$1/usr/bin"; echo hello > "$1/etc/motd"; echo bin > "$1/usr/bin/x"; chmod 755 "$1/usr/bin/x"; ln -s ../usr/bin/x "$1/etc/link"; }
mk "$T/a"; mk "$T/b"
out=$(bash "$C" --trees "$T/a" "$T/b"); rc=$?
[[ $rc == 0 && $out == *"SAME CONTENTS"* ]] && pass "identical trees: exit 0, SAME CONTENTS" || fail "same: rc=$rc $out"
echo changed > "$T/b/etc/motd"; out=$(bash "$C" --trees "$T/a" "$T/b"); rc=$?
[[ $rc == 1 && $out == *"changed:   etc/motd"* ]] && pass "changed file reported" || fail "changed: rc=$rc $out"
mk "$T/c"; chmod 700 "$T/c/usr/bin/x"; out=$(bash "$C" --trees "$T/a" "$T/c"); [[ $? == 1 && $out == *"changed:   usr/bin/x"* ]] && pass "mode change reported" || fail "mode: $out"
mk "$T/d"; echo k > "$T/d/etc/brlapi.key"; out=$(bash "$C" --trees "$T/a" "$T/d"); [[ $? == 1 && $out == *"only in B: etc/brlapi.key"* ]] && pass "extra file reported" || fail "extra: $out"
mk "$T/e"; ln -sfn /elsewhere "$T/e/etc/link"; out=$(bash "$C" --trees "$T/a" "$T/e"); [[ $? == 1 && $out == *"changed:   etc/link"* ]] && pass "symlink target change reported" || fail "link: $out"
mk "$T/f"; touch -d 2001-01-01 "$T/f/etc/motd"; out=$(bash "$C" --trees "$T/a" "$T/f"); [[ $? == 0 ]] && pass "mtime-only difference ignored (SOURCE_DATE_EPOCH pins those)" || fail "mtime: $out"
bash "$C" --trees "$T/a" >/dev/null 2>&1; [[ $? == 2 ]] && pass "bad usage exits 2" || fail "usage"
if command -v bsdtar >/dev/null && command -v mksquashfs >/dev/null && command -v xorriso >/dev/null && command -v unsquashfs >/dev/null; then
  for s in a b; do mkdir -p "$T/iso$s/arch/x86_64"; mksquashfs "$T/$s" "$T/iso$s/arch/x86_64/airootfs.sfs" -quiet -noappend >/dev/null; xorriso -as mkisofs -quiet -o "$T/$s.iso" "$T/iso$s" >/dev/null 2>&1; done
  out=$(bash "$C" "$T/a.iso" "$T/b.iso"); rc=$?
  [[ $rc == 1 && $out == *"changed:   airootfs-root/etc/motd"* ]] && pass "ISO mode: unpacks airootfs.sfs and finds the changed file" || fail "iso: rc=$rc $out"
else echo "skip ISO-mode check (needs bsdtar, mksquashfs, unsquashfs, xorriso)"; fi
grep -q 'tools/compare-isos.sh' docs/reproducible-builds.md && pass "documented" || fail "docs"
echo "compare-isos-check ok=$ok fails=$fails"; exit $((fails>0))
