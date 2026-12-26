#!/bin/bash
# desk-7: guided first-boot setup. Existing users already set up their desktop: mark it done
# (reopen with 'nessalk firstboot open'). Clipboard history now respects the privacy choice.
echo "Nessalk desk-7: first-boot setup (nessalk firstboot open), privacy choices"
skel=/etc/skel
d=.config/quickshell/nessalk-firstboot
mkdir -p "$HOME/$d" "$HOME/.config/nessalk"
[[ -f $skel/$d/shell.qml && ! -f $HOME/$d/shell.qml ]] && install -m644 "$skel/$d/shell.qml" "$HOME/$d/shell.qml"
[[ -f $HOME/.config/quickshell/nessalk-bar/Colors.qml && ! -f $HOME/$d/Colors.qml ]] && cp "$HOME/.config/quickshell/nessalk-bar/Colors.qml" "$HOME/$d/Colors.qml"
[[ -f $HOME/.config/nessalk/firstboot-done ]] || date -Is > "$HOME/.config/nessalk/firstboot-done"
h=$HOME/.config/hypr/hyprland.conf
if [[ -f $h ]]; then
  sed -i "s|^exec-once = wl-paste --watch cliphist store\$|exec-once = sh -c '[ -f ~/.config/nessalk/privacy/no-clipboard ] \|\| exec wl-paste --watch cliphist store'|" "$h"
  grep -q '^exec-once = nessalk-firstboot' "$h" || sed -i '0,/^exec-once = nessalk-welcome$/s//&\nexec-once = nessalk-firstboot auto   # guided setup until finished once/' "$h"
fi
true
