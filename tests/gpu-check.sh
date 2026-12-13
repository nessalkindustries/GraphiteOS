#!/bin/bash
# NVIDIA driver choice check (no VM, no GPU needed): graphite-gpu, the installer defaults and the
# --nvidia guard against lspci fixtures and stub pacman. Real driver behaviour on hardware is
# needs-physical-hardware (docs/nvidia.md). Sources for the rules: Arch wiki NVIDIA#Installation and
# NVIDIA's open-gpu-kernel-modules README (Turing and newer).
# shellcheck disable=SC2034  # variables are read inside check() strings (eval)
set -u
R=$(cd "$(dirname "$0")/.." && pwd); F=$R/tests/fixtures; ok=0; fails=0
pass() { echo "ok   $1"; ok=$((ok+1)); }
fail() { echo "FAIL $1"; fails=$((fails+1)); }
check() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; mkdir "$T/bin"
ln -s "$R/graphite/bin/graphite-gpu" "$T/bin/graphite-gpu"
cat > "$T/bin/pacman" <<'S'
#!/bin/sh
echo "pacman $*" >> "${STUB_LOG:-/dev/null}"
case $1 in -Qq) for p in $STUB_INSTALLED; do [ "$p" = "$2" ] && exit 0; done; exit 1 ;; esac
exit 0
S
printf '#!/bin/sh\necho "sudo $*" >> "${STUB_LOG:-/dev/null}"\nexec "$@"\n' > "$T/bin/sudo"
chmod +x "$T/bin"/*
G() { PATH="$T/bin:$PATH" STUB_INSTALLED="$K" GRAPHITE_LSPCI=$F/$1 graphite-gpu "${@:2}" 2>&1; }

# --- generation detection -------------------------------------------------------------------
K="linux"
check "RTX 2060 (Turing, 10de:1f08) is modern"      '[ "$(G lspci-turing.txt nvidia-support)" = modern ]'
check "RTX 3050 Mobile (Ampere) in a hybrid laptop is modern" '[ "$(G lspci-hybrid.txt nvidia-support)" = modern ]'
check "GTX 970 (Maxwell) is legacy"                 '[ "$(G lspci-maxwell.txt nvidia-support)" = legacy ]'
check "GTX 1060 (Pascal) is legacy"                 '[ "$(G lspci-amd-oldnv.txt nvidia-support)" = legacy ]'
check "Titan V (Volta, 10de:1d81, just below Turing) is legacy" '[ "$(G lspci-volta.txt nvidia-support)" = legacy ]'
check "no NVIDIA GPU (VM) reports none"             '[ "$(G lspci-vm.txt nvidia-support)" = none ]'
check "nvidia-support exit status is 0 only for modern" 'G lspci-turing.txt nvidia-support >/dev/null; a=$?; G lspci-maxwell.txt nvidia-support >/dev/null; b=$?; [ $a = 0 ] && [ $b != 0 ]'

# --- package plan per kernel set --------------------------------------------------------------
K="linux"
P=$(G lspci-turing.txt plan)
check "Turing + linux: nvidia-open, no lts/dkms"     'grep -qx nvidia-open <<<"$P" && ! grep -qE "nvidia-open-lts|dkms" <<<"$P"'
K="linux linux-lts"
P=$(G lspci-turing.txt plan)
check "Turing + linux + linux-lts: nvidia-open AND nvidia-open-lts (prebuilt, no dkms, no headers)" 'grep -qx nvidia-open <<<"$P" && grep -qx nvidia-open-lts <<<"$P" && ! grep -qE "dkms|headers" <<<"$P"'
check "Turing plan also has utils, lib32 utils, settings" 'grep -qx nvidia-utils <<<"$P" && grep -qx lib32-nvidia-utils <<<"$P" && grep -qx nvidia-settings <<<"$P"'
K="linux linux-lts linux-zen"
P=$(G lspci-turing.txt plan)
check "Turing + zen: nvidia-open-dkms with headers for every installed kernel, no prebuilt module" 'grep -qx nvidia-open-dkms <<<"$P" && grep -qx linux-headers <<<"$P" && grep -qx linux-lts-headers <<<"$P" && grep -qx linux-zen-headers <<<"$P" && ! grep -qxE "nvidia-open|nvidia-open-lts" <<<"$P"'
K="linux linux-lts"
P=$(G lspci-maxwell.txt plan)
check "Maxwell: no NVIDIA proprietary/open package, falls back to Mesa/nouveau (vulkan-nouveau)" '! grep -q "^nvidia" <<<"$P" && grep -qx vulkan-nouveau <<<"$P"'
S=$(G lspci-maxwell.txt status)
check "Maxwell status explains why and names the AUR legacy driver" 'grep -q "pre-Turing" <<<"$S" && grep -q "nvidia-580xx-dkms" <<<"$S" && grep -q "AUR" <<<"$S"'
P=$(G lspci-hybrid.txt plan)
check "Intel + RTX 3050 laptop: Mesa for Intel plus nvidia-open (both kernels)" 'grep -qx nvidia-open <<<"$P" && grep -qx nvidia-open-lts <<<"$P" && grep -qx vulkan-intel <<<"$P"'

# --- switching prebuilt -> dkms is a package conflict: setup must resolve it, not fail ------------
K="linux linux-lts linux-zen nvidia-open nvidia-open-lts nvidia-utils"; L=$T/setup.log; : > "$L"
STUB_LOG=$L G lspci-turing.txt setup --yes >/dev/null
check "setup with nvidia-open installed and zen added replaces it (pacman --ask 4)" 'grep -q "pacman -S --needed --noconfirm --ask 4 .*nvidia-open-dkms" "$L"'
K="linux linux-lts"; : > "$L"
STUB_LOG=$L G lspci-turing.txt setup --yes >/dev/null
check "normal setup does not use --ask 4" '! grep -q -- "--ask 4" "$L" && grep -q "nvidia-open-lts" "$L"'

# --- installer: GUI default and --nvidia guard ----------------------------------------------------
D() { PATH="$T/bin:$PATH" GRAPHITE_LSPCI=$F/$1 bash "$R/graphite/bin/graphite-installer" defaults 2>/dev/null | grep '^nvidia='; }
check "installer default: nvidia=1 for Turing"        '[ "$(D lspci-turing.txt)" = nvidia=1 ]'
check "installer default: nvidia=0 for Pascal (was 1 for any NVIDIA card)" '[ "$(D lspci-amd-oldnv.txt)" = nvidia=0 ]'
check "installer default: nvidia=0 for Maxwell and for no NVIDIA GPU" '[ "$(D lspci-maxwell.txt)" = nvidia=0 ] && [ "$(D lspci-vm.txt)" = nvidia=0 ]'
check "installer default: nvidia=1 for the hybrid RTX laptop" '[ "$(D lspci-hybrid.txt)" = nvidia=1 ]'
# ends at the install-image check that follows the guard; refuses anything longer than the guard itself
# (an unterminated range once pulled in the rest of the installer and ran it on the test host)
GUARD=$(sed -n '/^# --nvidia installs the open NVIDIA kernel modules/,/^# Install image check:/p' "$R/graphite/bin/graphite-iso-install" | sed '$d')
(( $(wc -l <<<"$GUARD") <= 20 )) || { echo "FAIL --nvidia guard extraction is $(wc -l <<<"$GUARD") lines (end marker missing); not running it"; exit 1; }
guard() { PATH="$T/bin:$PATH" GRAPHITE_LSPCI=$F/$1 bash -c 'log() { echo "log: $*"; }; NVIDIA=1; '"$GUARD"'
echo "NVIDIA=$NVIDIA"' 2>&1; }
check "--nvidia guard extracted from graphite-iso-install is non-empty" '[ -n "$GUARD" ]'
check "--nvidia on a Pascal-only PC: dropped with a clear message" 'o=$(guard lspci-amd-oldnv.txt); grep -q "^NVIDIA=0" <<<"$o" && grep -q "older than Turing" <<<"$o" && grep -q "AUR-only" <<<"$o"'
check "--nvidia on a Turing PC: kept"                 'grep -q "^NVIDIA=1" <<<"$(guard lspci-turing.txt)"'
check "--nvidia with no NVIDIA GPU detected (preparing another PC): kept" 'grep -q "^NVIDIA=1" <<<"$(guard lspci-vm.txt)"'

# --- packages.sh adds the LTS module only when linux-lts is installed -----------------------------
pk() { : > "$L"; PATH="$T/bin:$PATH" STUB_LOG=$L STUB_INSTALLED="$1" bash -c 'log() { :; }; PACKAGES=1; NVIDIA=1; PROFILE=desktop; source "$1/graphite/install/packages.sh"' _ "$R" >/dev/null 2>&1; grep '^pacman -Syu' "$L"; }
check "packages.sh: graphite-nvidia + nvidia-open-lts when linux-lts is installed" 'o=$(pk "linux linux-lts"); grep -q graphite-nvidia <<<"$o" && grep -q nvidia-open-lts <<<"$o"'
check "packages.sh: no nvidia-open-lts without linux-lts" 'o=$(pk "linux"); grep -q graphite-nvidia <<<"$o" && ! grep -q nvidia-open-lts <<<"$o"'
check "graphite-nvidia package list still has the prebuilt open module for the live ISO kernel" 'grep -qx nvidia-open "$R/graphite/packages/nvidia.txt"'
check "docs/nvidia.md cites the Arch wiki and NVIDIA's open modules" 'grep -q "wiki.archlinux.org/title/NVIDIA" "$R/docs/nvidia.md" && grep -q "open-gpu-kernel-modules" "$R/docs/nvidia.md"'

echo "gpu-check ok=$ok fails=$fails"; exit $((fails>0))
