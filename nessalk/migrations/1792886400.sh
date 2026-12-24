echo "Nessalk: start the bar with nessalk-bar (retries until waybar is up at login)"
f=$HOME/.config/hypr/hyprland.conf
if [[ -f $f ]] && grep -qx 'exec-once = waybar' "$f"; then
  sed -i 's/^exec-once = waybar$/exec-once = nessalk-bar/' "$f"
fi
true
