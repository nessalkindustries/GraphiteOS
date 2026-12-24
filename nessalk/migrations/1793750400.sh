#!/bin/bash
# crystal G branding: the default (nessalk-teal) theme now uses the crystal G wallpaper.
# Only users still on the stock teal wallpaper are switched; custom wallpapers are kept.
echo "Nessalk: new crystal G wallpaper and logo"
wp=$(cat "$HOME/.config/nessalk/current/wallpaper" 2>/dev/null)
[[ $(nessalk-theme current 2>/dev/null) == nessalk-teal ]] || exit 0
[[ -z $wp || $wp == /usr/share/backgrounds/nessalk/nessalk-teal.png || $wp == /usr/share/backgrounds/nessalk/nessalk.png ]] || exit 0
nessalk-theme apply >/dev/null 2>&1 || true
true
