#!/usr/bin/env bash
# shellcheck disable=SC2016  # check() takes eval strings on purpose
# Graphite installed-system self-test (enabled only by the QEMU harness).
# Multi-boot state machine; state lives on /home (separate subvolume, survives
# snapshot boots and rollbacks). All output goes to the serial console.
set -uo pipefail
U=${SELFTEST_USER:-tester}
ST=/home/.graphite-selftest; mkdir -p "$ST"
stage=$(cat "$ST/stage" 2>/dev/null || echo 1)
say() { echo "SELFTEST: $*" | tee -a "$ST/log"; }
fails=0
check() { if eval "$2" >/dev/null 2>&1; then say "ok   $1"; else say "FAIL $1"; fails=$((fails+1)); fi; }
# remote-update checks (after `graphite update`): $1 = graphite-config version before the update.
# Only meaningful when [graphite] is a remote repo. If the remote has nothing newer than what is
# installed that is reported as a skip, not a failure (it used to fail whenever the remote was not ahead).
remote_update_checks() {
  local pre=$1 post rem
  sed -n "/^\[graphite\]/,\$p" /etc/pacman.conf | grep -q "^Server = http" || return 0
  post=$(pacman -Q graphite-config | cut -d" " -f2); rem=$(pacman -Si graphite-config 2>/dev/null | awk '/^Version/{print $3}')
  say "diag remote update: graphite-config $pre -> $post (remote has ${rem:-unknown})"
  if [[ -n $rem && $rem == "$pre" ]]; then
    say "skip graphite update pull from the remote: the remote has nothing newer than $pre (publish a newer graphite-config to testing to exercise this)"
  else
    check "graphite update pulled the newer graphite-config from the remote repo" '[[ -n $rem && $post == "$rem" && $(vercmp "$post" "$pre") -gt 0 ]]'
  fi
  local krem
  # shellcheck disable=SC2034  # krem is read inside the eval'd check string
  krem=$(pacman -Si graphite-keyring 2>/dev/null | awk '/^Version/{print $3}')
  check "graphite-keyring is at the remote repo's version" '[[ -n $krem && $(pacman -Q graphite-keyring | cut -d" " -f2) == "$krem" ]]'
}
next() { echo "$1" > "$ST/stage"; sync; }
cmdline=$(cat /proc/cmdline)

# SELFTEST_MODE=quick is prepended by the harness for --profile quick:
# one boot, common_checks, optional update, then ALL DONE (no snapshot/rollback).
# SELFTEST_GROUPS is a comma-separated list; unset means all (desktop/full).
selftest_want() {
  local groups=${SELFTEST_GROUPS:-all} g
  [[ ${SELFTEST_MODE:-full} != quick || $groups == all ]] && return 0
  local IFS=,
  for g in $groups; do
    g=${g// /}
    [[ $g == all || $g == "$1" ]] && return 0
  done
  return 1
}


common_checks() {
  # we are part of the boot transaction ourselves, so 'is-system-running --wait'
  # would deadlock: wait (bounded) until our own job is the only one left instead
  for _ in $(seq 120); do
    [[ $(systemctl list-jobs --no-legend | grep -vc graphite-selftest) -eq 0 ]] && break
    sleep 5
  done
  check "no failed units ($(systemctl --failed --no-legend --plain | awk '{print $1}' | tr '\n' ' '))" '[[ -z $(systemctl --failed --no-legend --plain) ]]'
  check "root is LUKS2" 'cryptsetup status cryptroot | grep -q "type:.*LUKS2"'
  check "root on btrfs" '[[ $(findmnt -no FSTYPE /) == btrfs ]]'
  check "firewall table loaded (default-deny input)" 'nft list chain inet graphite_filter input | grep -q "policy drop"'
  check "zram swap active" 'grep -q zram /proc/swaps'
  check "sysctl swappiness=180" '[[ $(sysctl -n vm.swappiness) == 180 ]]'
  check "sysctl dmesg_restrict=1" '[[ $(sysctl -n kernel.dmesg_restrict) == 1 ]]'
  check "sudo needs a password for $U" '! runuser -u "$U" -- sudo -n true'
  check "user $U in wheel" 'id -nG "$U" | grep -qw wheel'
  check "root account locked" 'passwd -S root | grep -q " L "'
  check "kernels: linux + linux-lts on ESP" 'test -f /boot/vmlinuz-linux && test -f /boot/vmlinuz-linux-lts'
  check "GRUB has an LTS entry" 'grep -q "linux-lts" /boot/grub/grub.cfg'
  check "microcode loaded via initramfs (early)" 'grep -q "microcode" /etc/mkinitcpio.conf'
  check "timers enabled (fstrim paccache reflector snapper)" 'systemctl is-enabled fstrim.timer paccache.timer reflector.timer snapper-timeline.timer snapper-cleanup.timer'
  check "power-profiles-daemon active" 'systemctl is-active power-profiles-daemon'
  check "fwupd + arch-audit installed" 'pacman -Q fwupd arch-audit'
  check "grub-btrfsd active" 'systemctl is-active grub-btrfsd'
  check "resolv.conf is not the installer's temporary one" '! grep -q "graphite-iso-install: temporary" /etc/resolv.conf'
  check "nsswitch hosts restored (resolve)" 'grep -q "^hosts:.*resolve" /etc/nsswitch.conf'
  check "DNS works on the installed system" 'timeout 20 getent hosts archive.archlinux.org'
  say "diag sddm: $(systemctl is-enabled sddm.service 2>&1) / $(readlink /etc/systemd/system/display-manager.service 2>&1) / $(pacman -Q sddm 2>&1)"
  check "sddm enabled" 'systemctl is-enabled sddm'
  check "[graphite] repo listed after official repos" '[[ $(grep -n "^\[graphite\]" /etc/pacman.conf | cut -d: -f1) -gt $(grep -n "^\[extra\]" /etc/pacman.conf | cut -d: -f1) ]]'
  check "graphite-config owns skel + drop-ins" 'pacman -Qo /etc/skel/.config/hypr/hyprland.conf /etc/sysctl.d/90-graphite.conf | grep -q graphite-config'
  check "user theme files generated" "test -f /home/$U/.config/graphite/current/hyprland.conf"
  check "os-release says Graphite (ID=graphite, ID_LIKE=arch)" '( . /etc/os-release; [[ $ID == graphite && $ID_LIKE == arch ]] )'
  check "filesystem package files intact (pacman -Qk)" 'pacman -Qk filesystem'
  say "diag hyprland: $(pacman -Q hyprland)"
  check "hyprland not held via IgnorePkg (Lua config port done)" '! grep -Eq "^IgnorePkg.* hyprland( |$)" /etc/pacman.conf'
  check "hyprland >= 0.57 has Graphite's hyprland.lua + Lua theme/settings" "[ \"\$(vercmp \"\$(pacman -Q hyprland | cut -d' ' -f2)\" 0.57)\" -lt 0 ] || { head -1 /home/$U/.config/hypr/hyprland.lua | grep -q '^-- Graphite Hyprland config' && test -f /home/$U/.config/graphite/current/hyprland.lua && test -f /home/$U/.config/graphite/settings.lua; }"
  check "installed from the ISO's archive snapshot, updates back on the mirrorlist" '! grep -q "^Server = https://archive.archlinux.org" /etc/pacman.conf'
  check "portals installed" 'pacman -Q xdg-desktop-portal-hyprland xdg-desktop-portal-gtk'
  # milestone base-1: opt-in Secure Boot tooling, signed repo, build manifest
  say "diag secureboot: $(graphite secureboot status 2>&1 | tr '\n' ';')"
  check "graphite secureboot status (UEFI, read-only)" 'o=$(graphite secureboot status 2>&1) && [[ $o == *"firmware:     UEFI"* ]]'
  check "secure boot stays opt-in (sbctl not installed by default)" '! pacman -Q sbctl'
  check "secureboot plan targets GRUB + both kernels" 'p=$(graphite secureboot plan); grep -q grubx64.efi <<<"$p" && grep -q vmlinuz-linux-lts <<<"$p"'
  if [[ -f /var/lib/graphite/repo/graphite.pub ]]; then
    check "[graphite] repo requires signatures" 'sed -n "/^\[graphite\]/,\$p" /etc/pacman.conf | grep -q "^SigLevel = Required"'
    check "[graphite] key locally trusted" 'pacman-key --list-keys "$(cat /var/lib/graphite/repo/graphite.fpr)"'
    # Same workaround as graphite-iso-install / graphite update: drop the cached
    # [graphite] db+sig so -Sy cannot keep a newer local db and fetch only an older .sig.
    check "[graphite] db signature verifies" 'rm -f /var/lib/pacman/sync/graphite.db /var/lib/pacman/sync/graphite.db.sig && pacman -Sy --noconfirm >/dev/null && pacman -Si graphite-config'
    # base-3: keyring package + remote repo
    check "graphite-keyring installed and populated" 'pacman -Q graphite-keyring && pacman-key --list-keys "$(cat /var/lib/graphite/repo/graphite.fpr)" | grep -q "\[ *full *\]"'
    if sed -n "/^\[graphite\]/,\$p" /etc/pacman.conf | grep -q "^Server = http"; then
      check "[graphite] remote server listed first, local copy as fallback" 's=$(sed -n "/^\[graphite\]/,\$p" /etc/pacman.conf | grep "^Server"); [[ $(head -1 <<<"$s") == "Server = http"* && $(sed -n 2p <<<"$s") == "Server = file:///var/lib/graphite/repo" ]]'
    fi
    check "graphite repo status" 'o=$(graphite repo 2>&1) && grep -q "keyring: graphite-keyring" <<<"$o" && grep -q "graphite-config" <<<"$o"'
    say "diag repo: $(graphite repo 2>&1 | tr '\n' ';')"
  else
    say "diag: [graphite] repo unsigned in this build"
  fi
}

case $stage in
1)
  say "STAGE1 begin (fresh install, first boot)"
  # TEST-ONLY package injection fallback: autoinstall normally injects before
  # first boot; if that missed, fetch the harness script (only when --packages
  # set HARNESS_INJECT_HOST). A missing marker + no host is a no-op.
  if [[ -n ${HARNESS_INJECT_HOST:-} && ! -f /var/lib/graphite/harness-injected-packages ]]; then
    if curl -fsS "$HARNESS_INJECT_HOST/inject-packages.sh" -o /tmp/inject-packages.sh; then
      say "injecting TEST-ONLY packages on first boot"
      if bash /tmp/inject-packages.sh; then say "ok   TEST-ONLY package injection"; else say "FAIL TEST-ONLY package injection"; fails=$((fails+1)); fi
    fi
  fi
  common_checks
  if [[ ${SELFTEST_MODE:-full} == quick ]]; then
    say "diag: enable sddm on the booted system -> $(systemctl enable sddm.service 2>&1 | tr '\n' ' ') rc=${PIPESTATUS[0]}"
    if selftest_want update; then
      pre=$(pacman -Q graphite-config | cut -d" " -f2)
      say "running graphite update --yes (news check, -Syu, migrations, pacdiff)"
      if HOME=/root graphite update --yes > "$ST/update.log" 2>&1; then say "ok   graphite update"; else say "FAIL graphite update"; tail -20 "$ST/update.log"; fails=$((fails+1)); fi
      remote_update_checks "$pre"
      say "running full pacman -Syu"
      if pacman -Syu --noconfirm > "$ST/syu.log" 2>&1; then say "ok   pacman -Syu"; else say "FAIL pacman -Syu"; tail -20 "$ST/syu.log"; fails=$((fails+1)); fi
      check "graphite update took a labelled pre-update snapshot" 'grep -q "pre-update snapshot: #" "$ST/update.log" && snapper -c root list | grep -q "graphite update"'
      sed 's/^/  | /' "$ST/update.log" | tail -15
    else
      say "quick: skipping graphite update (pass --checks update to include it)"
    fi
    say "ALL DONE fails=$fails"
    systemctl disable graphite-selftest.service >/dev/null 2>&1
    if systemctl is-enabled sddm.service >/dev/null 2>&1; then
      mkdir -p /etc/sddm.conf.d
      printf '[Autologin]\nUser=%s\nSession=hyprland\n' "$U" > /etc/sddm.conf.d/99-harness-autologin.conf
    fi
    systemctl poweroff
    exit 0
  fi
  say "diag: enable sddm on the booted system -> $(systemctl enable sddm.service 2>&1 | tr '\n' ' ') rc=${PIPESTATUS[0]}"
  check "snapper root config" 'snapper -c root list'
  pre=$(pacman -Q graphite-config | cut -d" " -f2)
  say "running graphite update --yes (news check, -Syu, migrations, pacdiff)"
  if HOME=/root graphite update --yes > "$ST/update.log" 2>&1; then say "ok   graphite update"; else say "FAIL graphite update"; tail -20 "$ST/update.log"; fails=$((fails+1)); fi
  remote_update_checks "$pre"
  say "running full pacman -Syu"
  if pacman -Syu --noconfirm > "$ST/syu.log" 2>&1; then say "ok   pacman -Syu"; else say "FAIL pacman -Syu"; tail -20 "$ST/syu.log"; fails=$((fails+1)); fi
  check "graphite update took a labelled pre-update snapshot" 'grep -q "pre-update snapshot: #" "$ST/update.log" && snapper -c root list | grep -q "graphite update"'
  sed 's/^/  | /' "$ST/update.log" | tail -15
  say "installing cowsay (snap-pac pre/post) for the rollback test"
  pacman -Q cowsay >/dev/null 2>&1 && pacman -Rns --noconfirm cowsay >/dev/null 2>&1  # reused disk: start clean
  pacman -S --noconfirm cowsay >/dev/null 2>&1
  check "fstab mounts by subvol name only (rollback-safe)" '! grep -q subvolid= /etc/fstab'
  check "snap-pac created pre/post snapshots" '[[ $(snapper --csvout -c root list --columns type | grep -cE "^(pre|post)$") -ge 2 ]]'
  pre=$(snapper --csvout -c root list --columns number,type,description | awk -F, '$2=="pre" && /cowsay/ {n=$1} END{print n}')
  echo "$pre" > "$ST/pre"; say "rollback target (pre-cowsay snapshot) = $pre"
  grub-mkconfig -o /boot/grub/grub.cfg 2>&1 | grep -i "btrfs\|error\|snapshot" | sed "s/^/  grub-mkconfig| /" | tail -6
  check "grub-btrfs generated snapshot entries" 'grep -q "menuentry\|submenu" /boot/grub/grub-btrfs.cfg'
  idx=$(awk '/^[[:space:]]*(menuentry|submenu) /{i++} /^[[:space:]]*submenu .*snapshots/{print i-1; exit}' /boot/grub/grub.cfg)
  say "SNAPMENU index=${idx:-unknown}"
  say "STAGE1 done fails=$fails"; next 2; systemctl reboot ;;
2)
  if [[ $cmdline == *"@snapshots/"* ]]; then
    say "ok   booted a read-only snapshot from GRUB: $(grep -o 'rootflags=[^ ]*' /proc/cmdline)"
    check "snapshot boot reached multi-user" 'systemctl is-active multi-user.target'
  else
    say "FAIL snapshot boot: booted the normal root, not a snapshot"; fails=$((fails+1))
  fi
  next 3; systemctl reboot ;;
3)
  say "STAGE3 normal boot: rollback test"
  check "cowsay present before rollback" 'command -v cowsay'
  pre=$(cat "$ST/pre")
  if graphite rollback "$pre" > "$ST/rollback.log" 2>&1; then say "ok   graphite rollback $pre"; else say "FAIL graphite rollback"; cat "$ST/rollback.log"; fi
  next 4; systemctl reboot ;;
4)
  say "STAGE4 after rollback"
  check "cowsay gone after rollback (root restored)" '! command -v cowsay'
  check "pacman usable after rollback (no stale db.lck)" '! test -e /var/lib/pacman/db.lck && pacman -Q base'
  check "root subvolume is writable after rollback (ro=false)" 'btrfs property get / ro 2>/dev/null | grep -q "ro=false"'
  check "root filesystem accepts writes after rollback" 'f=/.graphite-rollback-write-test && printf ok > "$f" && [ "$(cat "$f")" = ok ] && rm -f "$f"'
  common_checks
  grub-mkconfig -o /boot/grub/grub.cfg 2>&1 | grep -i "btrfs\|error\|snapshot" | sed "s/^/  grub-mkconfig| /" | tail -6
  check "grub-btrfs still finds snapshots after a rollback" 'grep -q "menuentry\|submenu" /boot/grub/grub-btrfs.cfg'
  say "ALL DONE fails=$fails"
  systemctl disable graphite-selftest.service >/dev/null 2>&1
  # harness-only: autologin for the screenshot boot that follows (installed systems never get this)
  if systemctl is-enabled sddm.service >/dev/null 2>&1; then
    mkdir -p /etc/sddm.conf.d
    printf '[Autologin]\nUser=%s\nSession=hyprland\n' "$U" > /etc/sddm.conf.d/99-harness-autologin.conf
  fi
  systemctl poweroff ;;
esac
