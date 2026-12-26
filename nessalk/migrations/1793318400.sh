#!/bin/bash
# desk-6: Settings app (Super+I) and ~/.config/nessalk/settings.conf sourced by Hyprland
echo "Nessalk desk-6: Settings app (Super+I or 'nessalk settings')"
skel=/etc/skel
d=.config/quickshell/nessalk-settings
mkdir -p "$HOME/$d"
[[ -f $skel/$d/shell.qml && ! -f $HOME/$d/shell.qml ]] && install -m644 "$skel/$d/shell.qml" "$HOME/$d/shell.qml"
[[ -f $HOME/.config/quickshell/nessalk-bar/Colors.qml && ! -f $HOME/$d/Colors.qml ]] && cp "$HOME/.config/quickshell/nessalk-bar/Colors.qml" "$HOME/$d/Colors.qml"
nessalk-settings init
h=$HOME/.config/hypr/hyprland.conf
# shellcheck disable=SC2016  # literal $mod
if [[ -f $h ]] && ! grep -qE '^bind[a-z]* *= *\$mod, *I,' "$h"; then
  # shellcheck disable=SC2016
  sed -i '0,/^bind = \$mod, A, exec, nessalk-control/s//bind = $mod, I, exec, nessalk-settings toggle                 # Settings\n&/' "$h"
fi
if [[ -f $h ]] && ! grep -q '^source = ~/.config/nessalk/settings.conf' "$h"; then
  printf '\n# Nessalk Settings app (nessalk-settings) writes this file; keep it last\nsource = ~/.config/nessalk/settings.conf\n' >> "$h"
fi
true
