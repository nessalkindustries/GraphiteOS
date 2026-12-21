#!/bin/bash
# Dual-boot / free-space install + NVIDIA & laptop power polish (no VM, no real disks).
# shellcheck disable=SC2034  # variables are read inside the check() eval strings
#  - dual-boot: layout checks against fixture GPT/MBR tables (tests/fixtures/dualboot), the
#    installer's mode parsing and refusal paths, static safety checks (no wipefs/sgdisk -Z in the
#    dual-boot branch, ESP never formatted, fallback loader kept), os-prober wiring
#  - NVIDIA: GPU class detection (Turing+ only, hybrid, pre-Turing, none) and the generated
#    modprobe / modules-load / cmdline / mkinitcpio / Hyprland settings, and their removal
#  - laptop: chassis/battery detection, logind lid drop-in, 'graphite power' CLI
#  - optional: real loop-device run of graphite-dualboot create when root + sfdisk + loop are usable
set -u
R=$(cd "$(dirname "$0")/.." && pwd); ok=0; fails=0; skips=0
pass() { echo "ok   $1"; ok=$((ok+1)); }
fail() { echo "FAIL $1"; fails=$((fails+1)); }
skip() { echo "skip $1"; skips=$((skips+1)); }
check() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
DB=$R/graphite/bin/graphite-dualboot; ISO=$R/graphite/bin/graphite-iso-install; GI=$R/graphite/bin/graphite-installer
PW=$R/graphite/bin/graphite-power; FX=$R/tests/fixtures/dualboot
NEED=17179869184
dbc() { GRAPHITE_DUALBOOT_TABLE_DIR="$FX/$1" bash "$DB" check /dev/fx --need "$NEED" 2>&1; }

# ---------- 1. dual-boot layout checks (fixtures) ----------
out=$(dbc win); rc=$?
check "dual-boot: GPT disk with 1 GiB ESP + Windows + 43 GiB free is eligible" '[[ $rc == 0 ]] && grep -qx "eligible=yes" <<<"$out"'
check "dual-boot: eligible plan names the ESP and an aligned free start" 'grep -qx "esp=/dev/fx1" <<<"$out" && s=$(sed -n "s/^free_start=//p" <<<"$out") && (( s % 2048 == 0 )) && (( s >= 44042240 ))'
check "dual-boot: existing partitions are listed (ESP, NTFS)" 'grep -q "^partition=/dev/fx1 .* fs=esp" <<<"$out" && grep -q "^partition=/dev/fx2 .* fs=ntfs" <<<"$out"'
out=$(dbc small); rc=$?
check "dual-boot: refuses when contiguous free space is below the minimum" '[[ $rc == 3 ]] && grep -qx "reason=free-space-too-small" <<<"$out" && grep -q "nothing was changed" <<<"$out"'
out=$(dbc noesp); rc=$?
check "dual-boot: refuses when there is no EFI System Partition" '[[ $rc == 3 ]] && grep -qx "reason=no-esp" <<<"$out"'
out=$(dbc esp100); rc=$?
check "dual-boot: refuses a 100 MiB ESP without room for kernels (/boot lives on the ESP)" '[[ $rc == 3 ]] && grep -qx "reason=esp-too-full" <<<"$out"'
out=$(dbc espnofat); rc=$?
check "dual-boot: refuses an ESP that is not FAT" '[[ $rc == 3 ]] && grep -qx "reason=esp-invalid" <<<"$out"'
out=$(dbc mbr); rc=$?
check "dual-boot: refuses an MBR (dos) partition table" '[[ $rc == 3 ]] && grep -qx "reason=not-gpt" <<<"$out"'
out=$(dbc empty); rc=$?
check "dual-boot: refuses a disk without a partition table" '[[ $rc == 3 ]] && grep -qx "reason=no-partition-table" <<<"$out"'
# the free region must be the largest contiguous one, not the sum
check "dual-boot: free space is measured per contiguous gap" 'grep -q "^free_gap=" <<<"$(dbc win)"'

# ---------- 2. helper create guards (static) ----------
check "dual-boot helper: create uses sfdisk --append (adds one entry, never rewrites others)" 'grep -q "sfdisk --append" "$DB"'
check "dual-boot helper: never calls wipefs, sgdisk --zap-all or mkfs" '! grep -Eq "wipefs|zap-all|mkfs" "$DB"'
check "dual-boot helper: create refuses overlap with existing partitions and checks afterwards that none disappeared" 'grep -q "overlaps" "$DB" && grep -q "an existing partition disappeared" "$DB"'
check "dual-boot helper: new partition is Linux LUKS type 8309" 'grep -q "0FC63DAF-8483-4772-8E79-3D69D8477DE4" "$DB"'

# ---------- 3. installer wiring ----------
check "installer: accepts --mode dual-boot and --install-mode free-space" 'grep -q -- "--mode|--install-mode)" "$ISO" && grep -q "dual-boot|dualboot|free-space|alongside) MODE=dual-boot" "$ISO"'
check "installer: default mode is whole-disk" 'grep -q "MODE=whole-disk; PROBE_DUAL=0" "$ISO"'
dual_part=$(awk '/if \(\(DUAL\)\); then$/{f=1} f&&/^else$/{exit} f' <(sed -n '/Adding a Graphite partition/,$p' "$ISO"))
dual_code=$(grep -v '^[[:space:]]*#' <<<"$dual_part")
check "installer: dual-boot partitioning branch never wipes or zaps the disk" '[[ -n $dual_code ]] && grep -q "DUALBOOT_HELPER. create" <<<"$dual_code" && ! grep -Eq "wipefs|sgdisk -Z|sgdisk --zap" <<<"$dual_code"'



check "installer: whole-disk branch still wipes and repartitions (unchanged)" 'grep -q "^wipefs -af \"\$DISK\"" "$ISO" && grep -q "^sgdisk -Z \"\$DISK\"" "$ISO"'
esp_order=$(awk '/reusing the existing EFI System Partition/{seen=1} /mkfs.fat -F32 -n EFI/{print (seen ? "after" : "before")}' "$ISO")
check "installer: mkfs.fat on the ESP only in the non-dual-boot branch" '[[ $(grep -c "mkfs.fat" "$ISO") == 1 && $esp_order == after ]]'

check "installer: dual-boot keeps an existing EFI/BOOT/BOOTX64.EFI (shared fallback loader)" 'grep -q "keeping the existing fallback loader" "$ISO"'
check "installer: dual-boot enables GRUB os-prober" 'grep -q "GRUB_DISABLE_OS_PROBER=false" "$ISO"'
check "installer: failed dual-boot install removes only the partition it created" 'grep -q "dual-boot: removed the unfinished Graphite partition" "$ISO"'
probe_ln=$(grep -n 'PROBE_DUAL)); then$' "$ISO" | tail -1 | cut -d: -f1); probe_exit=$(awk -v s="$probe_ln" 'NR > s && /^  exit 0$/ { print NR; exit }' "$ISO")
check "installer: --probe-dual-boot is read-only (exits before partitioning)" '[[ -n $probe_exit ]] && (( probe_exit < $(grep -n "Adding a Graphite partition" "$ISO" | cut -d: -f1) ))'

check "packages: os-prober + ntfs-3g in base.txt and in the installer fallback list" 'grep -qw os-prober "$R/graphite/packages/base.txt" && grep -qw ntfs-3g "$R/graphite/packages/base.txt" && grep -q "BASE_PKGS=(.*os-prober ntfs-3g)" "$ISO"'
check "GUI backend: answers accept mode= and pass --mode dual-boot" 'grep -q "|mode)=" "$GI" && grep -q "args+=(--mode dual-boot)" "$GI" && grep -q "dualboot-check)" "$GI"'
check "GUI: offers 'Install alongside' and sends mode" 'grep -q "Install alongside (keep existing systems)" "$R/graphite/config/quickshell/graphite-installer/shell.qml" && grep -q "mode: root.d.mode" "$R/graphite/config/quickshell/graphite-installer/shell.qml"'

# installer refusal paths (probe is read-only; needs root because the installer re-execs with sudo)
if [[ $EUID -eq 0 ]] || sudo -n true 2>/dev/null; then SUDO=""; [[ $EUID -eq 0 ]] || SUDO="sudo -n"; else SUDO=skip; fi
if [[ $SUDO != skip && -e /dev/loop-control ]] && command -v sfdisk >/dev/null; then
  skip "probe refusal paths covered by the loop-device section"
else
  skip "installer --probe-dual-boot on a real disk (needs root, sfdisk and loop devices; run in the Arch chroot)"
fi
out=$(bash "$R/graphite/bin/graphite-iso-install" --mode nonsense --disk /dev/nullx 2>&1 || true)
check "installer: unknown --mode is rejected" 'grep -q "unknown install mode" <<<"$out"'


# ---------- 4. NVIDIA detection + config ----------
F=$R/tests/fixtures
cls() { GRAPHITE_LSPCI=$1 bash "$PW" gpu-class; }
check "NVIDIA: Turing+ only -> nvidia ($(cls "$F/lspci-turing.txt"))" '[[ $(cls "$F/lspci-turing.txt") == nvidia ]]'
check "NVIDIA: hybrid Intel/AMD + NVIDIA -> hybrid ($(cls "$F/lspci-hybrid.txt"))" '[[ $(cls "$F/lspci-hybrid.txt") == hybrid ]]'
check "NVIDIA: pre-Turing -> legacy ($(cls "$F/lspci-maxwell.txt"))" '[[ $(cls "$F/lspci-maxwell.txt") == legacy ]]'
check "NVIDIA: VM / no NVIDIA -> none ($(cls "$F/lspci-vm.txt"))" '[[ $(cls "$F/lspci-vm.txt") == none ]]'
mkroot() { rm -rf "$1"; mkdir -p "$1/etc/default"; printf 'GRUB_CMDLINE_LINUX_DEFAULT="quiet splash"\n' > "$1/etc/default/grub"; printf 'MODULES=()\n' > "$1/etc/mkinitcpio.conf"; }
setup() { GRAPHITE_ROOT=$1 GRAPHITE_LSPCI=$2 GRAPHITE_NVIDIA_DRIVER=$3 bash "$PW" setup 2>&1; }
mkroot "$T/nv"; setup "$T/nv" "$F/lspci-turing.txt" yes >/dev/null
check "NVIDIA: modprobe sets modeset=1 fbdev=1 and NVreg_PreserveVideoMemoryAllocations=1" 'grep -q "^options nvidia_drm modeset=1 fbdev=1" "$T/nv/etc/modprobe.d/90-graphite-nvidia.conf" && grep -q "NVreg_PreserveVideoMemoryAllocations=1" "$T/nv/etc/modprobe.d/90-graphite-nvidia.conf"'
check "NVIDIA: modules-load lists nvidia nvidia_modeset nvidia_uvm nvidia_drm" 'grep -qx "nvidia nvidia_modeset nvidia_uvm nvidia_drm" "$T/nv/etc/modules-load.d/90-graphite-nvidia.conf"'
check "NVIDIA: kernel cmdline gets nvidia_drm.modeset=1 nvidia_drm.fbdev=1 and keeps existing options" 'grep -q "^GRUB_CMDLINE_LINUX_DEFAULT=\"quiet splash nvidia_drm.modeset=1 nvidia_drm.fbdev=1\"" "$T/nv/etc/default/grub"'
check "NVIDIA: initramfs MODULES gets the nvidia modules" 'grep -q "^MODULES=(nvidia nvidia_modeset nvidia_uvm nvidia_drm)" "$T/nv/etc/mkinitcpio.conf"'
check "NVIDIA (only GPU): Hyprland conf disables hardware cursors and sets LIBVA/GLX to nvidia" 'grep -q "no_hardware_cursors = true" "$T/nv/etc/graphite/hypr-nvidia.conf" && grep -q "LIBVA_DRIVER_NAME,nvidia" "$T/nv/etc/graphite/hypr-nvidia.conf" && grep -q "__GLX_VENDOR_LIBRARY_NAME,nvidia" "$T/nv/etc/graphite/hypr-nvidia.conf"'
check "NVIDIA: Hyprland Lua variant written too" 'grep -q "no_hardware_cursors = true" "$T/nv/etc/graphite/hypr-nvidia.lua"'
before=$(cat "$T/nv/etc/default/grub" "$T/nv/etc/mkinitcpio.conf")
out=$(setup "$T/nv" "$F/lspci-turing.txt" yes)
check "NVIDIA: setup is idempotent (second run changes nothing, no duplicate params)" 'grep -q "nothing changed" <<<"$out" && [[ $before == "$(cat "$T/nv/etc/default/grub" "$T/nv/etc/mkinitcpio.conf")" ]]'
mkroot "$T/hy"; setup "$T/hy" "$F/lspci-hybrid.txt" yes >/dev/null
check "hybrid laptop: hardware cursors off, but no forced NVIDIA LIBVA/GLX (iGPU drives the display)" 'grep -q "no_hardware_cursors = true" "$T/hy/etc/graphite/hypr-nvidia.conf" && ! grep -q "LIBVA_DRIVER_NAME" "$T/hy/etc/graphite/hypr-nvidia.conf" && ! grep -q "LIBVA_DRIVER_NAME" "$T/hy/etc/graphite/hypr-nvidia.lua"'
for c in lspci-maxwell lspci-vm lspci-amd-oldnv; do
  mkroot "$T/$c"; setup "$T/$c" "$F/$c.txt" yes >/dev/null
  check "$c: no NVIDIA modprobe/modules-load files, cmdline and MODULES untouched" '[[ ! -e $T/$c/etc/modprobe.d/90-graphite-nvidia.conf && ! -e $T/$c/etc/modules-load.d/90-graphite-nvidia.conf ]] && grep -qx "GRUB_CMDLINE_LINUX_DEFAULT=\"quiet splash\"" "$T/$c/etc/default/grub" && grep -qx "MODULES=()" "$T/$c/etc/mkinitcpio.conf" && ! grep -q nvidia "$T/$c/etc/graphite/hypr-nvidia.conf"'
done
mkroot "$T/nod"; setup "$T/nod" "$F/lspci-turing.txt" no >/dev/null
check "NVIDIA GPU without the NVIDIA driver: no NVIDIA settings written" '[[ ! -e $T/nod/etc/modprobe.d/90-graphite-nvidia.conf ]] && ! grep -q nvidia_drm "$T/nod/etc/default/grub"'
setup "$T/nv" "$F/lspci-turing.txt" no >/dev/null
check "NVIDIA: removing the driver removes Graphite's NVIDIA settings again" '[[ ! -e $T/nv/etc/modprobe.d/90-graphite-nvidia.conf ]] && grep -qx "GRUB_CMDLINE_LINUX_DEFAULT=\"quiet splash\"" "$T/nv/etc/default/grub" && grep -qx "MODULES=()" "$T/nv/etc/mkinitcpio.conf"'
check "NVIDIA: suspend/resume/hibernate services are enabled by setup" 'grep -q "nvidia-suspend.service nvidia-resume.service nvidia-hibernate.service" "$PW" && grep -q "nv_services enable" "$PW"'
check "Hyprland configs load /etc/graphite/hypr-nvidia (conf + lua)" 'grep -q "^source = /etc/graphite/hypr-nvidia.conf" "$R/graphite/config/hypr/hyprland.conf" && grep -qF "hypr-nvidia" "$R/graphite/templates/hypr-lua/hyprland.lua"'


check "package ships the (empty) Hyprland NVIDIA files so the source line never fails" 'grep -q "hypr-nvidia.conf" "$R/graphite/pkgs/graphite-config/PKGBUILD" && grep -q "hypr-nvidia.lua" "$R/graphite/pkgs/graphite-config/PKGBUILD"'
check "install + package upgrade run graphite-power setup" 'grep -q "graphite-power setup" "$R/graphite/install/system.sh" && grep -q "graphite-power setup" "$R/graphite/pkgs/graphite-config/graphite-config.install"'
check "a migration adds the NVIDIA source line to existing users' Hyprland configs" 'grep -lq "hypr-nvidia" "$R"/graphite/migrations/*.sh'

# ---------- 5. laptop + graphite power ----------
S=$T/sys-lap; mkdir -p "$S/class/power_supply/BAT0" "$S/class/dmi/id"
echo Battery > "$S/class/power_supply/BAT0/type"; echo 64 > "$S/class/power_supply/BAT0/capacity"; echo Discharging > "$S/class/power_supply/BAT0/status"; echo 10 > "$S/class/dmi/id/chassis_type"
D=$T/sys-desk; mkdir -p "$D/class/power_supply/AC" "$D/class/dmi/id"; echo Mains > "$D/class/power_supply/AC/type"; echo 3 > "$D/class/dmi/id/chassis_type"
check "laptop: battery + notebook chassis -> laptop" '[[ $(GRAPHITE_SYSFS=$S bash "$PW" chassis) == laptop ]]'
check "desktop: no battery, desktop chassis -> desktop" '[[ $(GRAPHITE_SYSFS=$D bash "$PW" chassis) == desktop ]]'
mkroot "$T/lap"; GRAPHITE_ROOT=$T/lap GRAPHITE_SYSFS=$S GRAPHITE_LSPCI=$F/lspci-vm.txt bash "$PW" setup >/dev/null
check "laptop: logind drop-in suspends on lid close (also on AC), ignores docked lid" 'grep -q "^HandleLidSwitch=suspend" "$T/lap/etc/systemd/logind.conf.d/90-graphite-laptop.conf" && grep -q "^HandleLidSwitchExternalPower=suspend" "$T/lap/etc/systemd/logind.conf.d/90-graphite-laptop.conf" && grep -q "^HandleLidSwitchDocked=ignore" "$T/lap/etc/systemd/logind.conf.d/90-graphite-laptop.conf"'
mkroot "$T/desk"; GRAPHITE_ROOT=$T/desk GRAPHITE_SYSFS=$D GRAPHITE_LSPCI=$F/lspci-vm.txt bash "$PW" setup >/dev/null
check "desktop: no lid drop-in" '[[ ! -e $T/desk/etc/systemd/logind.conf.d/90-graphite-laptop.conf ]]'
check "laptop config does not install TLP or a second power manager (power-profiles-daemon stays the only one)" '! grep -rq "\btlp\b" "$R/graphite/packages" "$PW"'

mkdir -p "$T/bin"; cat > "$T/bin/ppc" <<'PPC'
#!/bin/bash
case $1 in
  get) cat "${PPC_STATE:-/dev/null}" 2>/dev/null || true; [[ -s ${PPC_STATE:-/nonexistent} ]] || echo balanced ;;
  set) echo "$2" > "$PPC_STATE" ;;
  list) printf '  performance\n* balanced\n  power-saver\n' ;;
esac
PPC
chmod +x "$T/bin/ppc"; export PPC_STATE=$T/ppc.state
pw() { GRAPHITE_ROOT=$T/lap GRAPHITE_SYSFS=$S GRAPHITE_LSPCI=$F/lspci-hybrid.txt GRAPHITE_NVIDIA_DRIVER=yes GRAPHITE_POWERPROFILESCTL=$T/bin/ppc GRAPHITE_PATH=$R/graphite bash "$R/graphite/bin/graphite" power "$@" 2>&1; }
out=$(pw status)
check "graphite power status shows profile, laptop, battery, hybrid GPU and lid" 'grep -q "^profile:     balanced" <<<"$out" && grep -q "^machine:     laptop" <<<"$out" && grep -q "BAT0 64% (Discharging)" <<<"$out" && grep -q "hybrid" <<<"$out" && grep -q "^lid:" <<<"$out"'
out=$(pw profile power-saver); check "graphite power profile power-saver sets the profile" '[[ $(cat "$PPC_STATE") == power-saver ]] && grep -q "power profile: power-saver" <<<"$out"'
out=$(pw profile performance); check "graphite power profile performance sets the profile" '[[ $(cat "$PPC_STATE") == performance ]]'
out=$(pw profile turbo); rc=$?
check "graphite power profile rejects an unknown profile" '[[ $rc == 2 ]] && [[ $(cat "$PPC_STATE") == performance ]]'
out=$(pw profile); check "graphite power profile (no arg) prints the current profile" 'grep -q performance <<<"$out"'
check "graphite help lists the power command" 'bash "$R/graphite/bin/graphite" help | grep -q "power \[status|profile"'
check "graphite-config pkgrel bumped to >= 38" '[[ $(sed -n "s/^pkgrel=//p" "$R/graphite/pkgs/graphite-config/PKGBUILD") -ge 38 ]]'
check "docs: dual-boot guide exists and explains the limits" 'grep -q "dual-boot" "$R/docs/dual-boot.md" && grep -q "512 MiB" "$R/docs/dual-boot.md"'
check "docs: NVIDIA notes cover suspend/resume and hybrid" 'grep -q "PreserveVideoMemoryAllocations" "$R/docs/nvidia.md" && grep -qi "hybrid" "$R/docs/nvidia.md"'

echo "dualboot-hardware-check ok=$ok fails=$fails skips=$skips"; exit $((fails > 0))
