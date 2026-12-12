#!/bin/bash
# docs/hardware-matrix.md: every row has a known status; "verified" needs evidence that is not a VM or box
# test; the doc says everything is unverified until tested (no VM, no root).
set -u
R=$(cd "$(dirname "$0")/.." && pwd); ok=0; fails=0
check() { if eval "$2"; then echo "ok   $1"; ok=$((ok+1)); else echo "FAIL $1"; fails=$((fails+1)); fi; }
D=$R/docs/hardware-matrix.md
check "docs/hardware-matrix.md exists" '[ -f "$D" ]'
rows() { awk -F'|' 'NF>=6 && $2 !~ /Area|---/ {gsub(/^ +| +$/,"",$4); gsub(/^ +| +$/,"",$5); print $4"|"$5}' "$D" 2>/dev/null; }
check "matrix has at least 15 rows" '[ "$(rows | wc -l)" -ge 15 ]'
check "every status is unverified, vm-only or verified" '! rows | cut -d"|" -f1 | grep -vxE "unverified|vm-only|verified" | grep -q .'
check "verified rows cite evidence that is not a VM/box test" '! rows | awk -F"|" '"'"'$1=="verified" && ($2=="" || tolower($2) ~ /vm|qemu|harness|box test/)'"'"' | grep -q .'
check "GPU, Wi-Fi, Bluetooth, suspend and Secure Boot rows are present" 'for k in NVIDIA Wi-Fi Bluetooth Suspend "Secure Boot"; do grep -q "$k" "$D" || exit 1; done'
check "doc states everything is unverified until tested and ALPHA" 'grep -q "unverified until" "$D" && grep -q ALPHA "$D"'
echo "hw-matrix-check ok=$ok fails=$fails"; exit $((fails>0))
