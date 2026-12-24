#!/bin/bash
# Nessalk Store: the Quickshell app store window (~/.config/quickshell/nessalk-store) for existing users.
# Adds the store config and the current theme palette when they are missing; never overwrites a user's file.
echo "Nessalk Store: app store window (nessalk-store or 'nessalk store')"
skel=/etc/skel/.config/quickshell/nessalk-store
d=$HOME/.config/quickshell/nessalk-store
mkdir -p "$d"
[[ -f $skel/shell.qml && ! -f $d/shell.qml ]] && install -m644 "$skel/shell.qml" "$d/shell.qml"
[[ -f $HOME/.config/quickshell/nessalk-bar/Colors.qml && ! -f $d/Colors.qml ]] && cp "$HOME/.config/quickshell/nessalk-bar/Colors.qml" "$d/Colors.qml"
true
