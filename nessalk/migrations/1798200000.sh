#!/bin/bash
echo "Nessalk Welcome wizard (nessalk welcome) and monitor/dock hotplug (nessalk hardware monitors)"
# Welcome wizard (nessalk-welcome) + monitor/dock hotplug (nessalk-monitor-hotplug) for existing users.
# Installs the wizard config and theme palette when missing, switches the login line
# 'exec-once = nessalk-welcome' to '--autostart' (quiet once ~/.config/nessalk/welcome-done exists),
# and starts the hotplug helper. Existing users already know their desktop, so the wizard is marked
# done for them (open it any time with 'nessalk welcome'; show it at login again with 'nessalk welcome reset').
skel=/etc/skel/.config/quickshell/nessalk-welcome
d=$HOME/.config/quickshell/nessalk-welcome
mkdir -p "$d" "$HOME/.config/nessalk"
[[ -f $skel/shell.qml && ! -f $d/shell.qml ]] && install -m644 "$skel/shell.qml" "$d/shell.qml"
[[ -f $HOME/.config/quickshell/nessalk-bar/Colors.qml && ! -f $d/Colors.qml ]] && cp "$HOME/.config/quickshell/nessalk-bar/Colors.qml" "$d/Colors.qml"
[[ -f $HOME/.config/nessalk/welcome-done ]] || date -Is > "$HOME/.config/nessalk/welcome-done"
h=$HOME/.config/hypr/hyprland.conf
if [[ -f $h ]]; then
  sed -i 's|^exec-once = nessalk-welcome$|exec-once = nessalk-welcome --autostart|' "$h"
  if ! grep -q '^exec-once = nessalk-monitor-hotplug' "$h"; then
    if grep -q '^exec-once = nessalk-welcome --autostart' "$h"; then
      sed -i '0,/^exec-once = nessalk-welcome --autostart$/s//&\nexec-once = nessalk-monitor-hotplug   # clamshell\/dock layout on monitor connect\/disconnect/' "$h"
    else
      printf '%s\n' 'exec-once = nessalk-monitor-hotplug   # clamshell/dock layout on monitor connect/disconnect' >> "$h"
    fi
  fi
fi
true
