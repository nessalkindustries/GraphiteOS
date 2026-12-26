echo "Point configs at the renamed wallpaper path (/usr/share/backgrounds/nessalkos -> nessalk)"
# For systems set up before the NessalkOS -> Nessalk rename.
for f in "$HOME/.config/hypr/hyprpaper.conf" "$HOME/.config/hypr/hyprlock.conf"; do
  [[ -f $f ]] && sed -i 's#/usr/share/backgrounds/nessalkos/#/usr/share/backgrounds/nessalk/#g' "$f"
done
true
