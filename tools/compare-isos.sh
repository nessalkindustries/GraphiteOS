#!/usr/bin/env bash
# Compare two Graphite ISO builds file by file (docs/reproducible-builds.md), without diffoscope's
# RAM appetite: extract both ISOs (bsdtar), unpack each airootfs.sfs (unsquashfs), hash every file
# (path, type, mode, size, sha256; mtimes are not compared, SOURCE_DATE_EPOCH pins those) and list
# what differs. Also compares the recorded package lists and build-info.txt when they sit next to
# the ISOs. Read-only on the inputs; scratch goes to a temp dir that is removed afterwards.
#
#   tools/compare-isos.sh A.iso B.iso            exit 0 identical trees, 1 differences, 2 usage/error
#   tools/compare-isos.sh --trees DIR_A DIR_B    compare two already-extracted trees
set -euo pipefail
usage() { sed -n '2,10p' "$0" >&2; exit 2; }
manifest() {   # one sorted line per path: path type mode size sha256 (symlinks: their target)
  ( cd "$1" && find . -mindepth 1 -printf '%P\0' | sort -z | while IFS= read -r -d '' f; do
      if [[ -L $f ]]; then printf '%s\tlink\t-\t-\t%s\n' "$f" "$(readlink "$f")"
      elif [[ -d $f ]]; then printf '%s\tdir\t%s\t-\t-\n' "$f" "$(stat -c %a "$f")"
      elif [[ -f $f ]]; then printf '%s\tfile\t%s\t%s\t%s\n' "$f" "$(stat -c %a "$f")" "$(stat -c %s "$f")" "$(sha256sum < "$f" | cut -d' ' -f1)"
      else printf '%s\tother\t%s\t-\t-\n' "$f" "$(stat -c %a "$f")"; fi
    done )
}
extract() {    # ISO -> DIR (ISO files, airootfs.sfs unpacked into DIR/airootfs-root)
  local iso=$1 d=$2 sfs
  mkdir -p "$d"
  bsdtar -xf "$iso" -C "$d"
  chmod -R u+w "$d"
  while IFS= read -r sfs; do
    unsquashfs -no-progress -quiet -d "$d/$(basename "$sfs" .sfs)-root" "$sfs" >/dev/null
    rm -f "$sfs"
  done < <(find "$d" -name '*.sfs')
}
[[ $# -ge 2 ]] || usage
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
if [[ $1 == --trees ]]; then
  [[ $# -eq 3 && -d $2 && -d $3 ]] || usage
  A=$2; B=$3
else
  [[ $# -eq 2 && -f $1 && -f $2 ]] || usage
  for t in bsdtar unsquashfs; do command -v "$t" >/dev/null || { echo "compare-isos: needs $t" >&2; exit 2; }; done
  [[ $(sha256sum < "$1") == "$(sha256sum < "$2")" ]] && { echo "IDENTICAL: the two ISOs are byte-identical"; exit 0; }
  echo "ISOs differ byte-wise; comparing contents..."
  extract "$1" "$TMP/a"; extract "$2" "$TMP/b"; A=$TMP/a; B=$TMP/b
  for side in 1 2; do
    f=${!side}; d=$(dirname "$f")
    for meta in build-packages.txt build-info.txt; do [[ -f $d/$meta ]] && cp "$d/$meta" "$TMP/$meta.$side"; done
  done
fi
manifest "$A" > "$TMP/ma"; manifest "$B" > "$TMP/mb"
only_a=$(join -t $'\t' -v1 <(cut -f1 "$TMP/ma") <(cut -f1 "$TMP/mb") | wc -l)
only_b=$(join -t $'\t' -v2 <(cut -f1 "$TMP/ma") <(cut -f1 "$TMP/mb") | wc -l)
changed=$(join -t $'\t' "$TMP/ma" "$TMP/mb" | awk -F'\t' '$2!=$6 || $3!=$7 || $4!=$8 || $5!=$9 {print $1}')
total=$(wc -l < "$TMP/ma")
echo "files in A: $total   only in A: $only_a   only in B: $only_b   changed: $(grep -c . <<<"$changed" || true)"
join -t $'\t' -v1 <(cut -f1 "$TMP/ma") <(cut -f1 "$TMP/mb") | sed 's/^/  only in A: /' | head -50
join -t $'\t' -v2 <(cut -f1 "$TMP/ma") <(cut -f1 "$TMP/mb") | sed 's/^/  only in B: /' | head -50
[[ -n $changed ]] && sed 's/^/  changed:   /' <<<"$changed" | head -100
for meta in build-packages.txt build-info.txt; do
  if [[ -f $TMP/$meta.1 && -f $TMP/$meta.2 ]]; then
    if cmp -s "$TMP/$meta.1" "$TMP/$meta.2"; then echo "$meta: same"; else echo "$meta: DIFFERENT"; diff "$TMP/$meta.1" "$TMP/$meta.2" | head -20 || true; fi
  fi
done
if [[ $only_a == 0 && $only_b == 0 && -z $changed ]]; then echo "SAME CONTENTS: every file matches (path, type, mode, size, sha256)"; exit 0; fi
echo "DIFFERENT"; exit 1
