#!/bin/bash
echo "Graphite Welcome wizard (graphite welcome) and monitor/dock hotplug (graphite hardware monitors)"
# Welcome wizard (graphite-welcome) + monitor/dock hotplug (graphite-monitor-hotplug) for existing users.
# Installs the wizard config and theme palette when missing, switches the login line
# 'exec-once = graphite-welcome' to '--autostart' (quiet once ~/.config/graphite/welcome-done exists),
# and starts the hotplug helper. Existing users already know their desktop, so the wizard is marked
# done for them (open it any time with 'graphite welcome'; show it at login again with 'graphite welcome reset').
skel=/etc/skel/.config/quickshell/graphite-welcome
d=$HOME/.config/quickshell/graphite-welcome
mkdir -p "$d" "$HOME/.config/graphite"
[[ -f $skel/shell.qml && ! -f $d/shell.qml ]] && install -m644 "$skel/shell.qml" "$d/shell.qml"
[[ -f $HOME/.config/quickshell/graphite-bar/Colors.qml && ! -f $d/Colors.qml ]] && cp "$HOME/.config/quickshell/graphite-bar/Colors.qml" "$d/Colors.qml"
[[ -f $HOME/.config/graphite/welcome-done ]] || date -Is > "$HOME/.config/graphite/welcome-done"
h=$HOME/.config/hypr/hyprland.conf
if [[ -f $h ]]; then
  sed -i 's|^exec-once = graphite-welcome$|exec-once = graphite-welcome --autostart|' "$h"
  if ! grep -q '^exec-once = graphite-monitor-hotplug' "$h"; then
    if grep -q '^exec-once = graphite-welcome --autostart' "$h"; then
      sed -i '0,/^exec-once = graphite-welcome --autostart$/s//&\nexec-once = graphite-monitor-hotplug   # clamshell\/dock layout on monitor connect\/disconnect/' "$h"
    else
      printf '%s\n' 'exec-once = graphite-monitor-hotplug   # clamshell/dock layout on monitor connect/disconnect' >> "$h"
    fi
  fi
fi
true
