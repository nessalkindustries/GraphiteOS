#!/bin/bash
# Graphite Store: the Quickshell app store window (~/.config/quickshell/graphite-store) for existing users.
# Adds the store config and the current theme palette when they are missing; never overwrites a user's file.
echo "Graphite Store: app store window (graphite-store or 'graphite store')"
skel=/etc/skel/.config/quickshell/graphite-store
d=$HOME/.config/quickshell/graphite-store
mkdir -p "$d"
[[ -f $skel/shell.qml && ! -f $d/shell.qml ]] && install -m644 "$skel/shell.qml" "$d/shell.qml"
[[ -f $HOME/.config/quickshell/graphite-bar/Colors.qml && ! -f $d/Colors.qml ]] && cp "$HOME/.config/quickshell/graphite-bar/Colors.qml" "$d/Colors.qml"
true
