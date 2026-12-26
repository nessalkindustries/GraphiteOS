#!/bin/bash
echo "NVIDIA Hyprland settings: load /etc/nessalk/hypr-nvidia (written only on NVIDIA machines by nessalk power setup)"
# Existing users keep their own Hyprland config; add the one source line that lets Nessalk apply
# NVIDIA-only settings (no hardware cursors, NVIDIA VA-API/GLX on NVIDIA-only PCs). The files in
# /etc/nessalk are empty unless 'sudo nessalk power setup' found an NVIDIA GPU with its driver.
# Idempotent: skipped when the line is already there. Nothing else in the config is touched.
add_line() {   # add_line FILE ANCHOR_REGEX LINE
  local f=$1 anchor=$2 line=$3 tmp
  [[ -f $f ]] || return 0
  grep -Fq 'hypr-nvidia' "$f" && return 0
  tmp=$(mktemp "$f.XXXXXX") || return 0
  if grep -Eq "$anchor" "$f"; then
    awk -v a="$anchor" -v l="$line" '{ print } !done && $0 ~ a { print l; done = 1 }' "$f" > "$tmp"
  else
    { cat "$f"; [[ -z $(tail -c1 "$f") ]] || echo; printf '%s\n' "$line"; } > "$tmp"
  fi
  chmod --reference="$f" "$tmp" 2>/dev/null || chmod 644 "$tmp"
  mv -f "$tmp" "$f"
  echo "  added the NVIDIA settings line to ${f/#$HOME/~}"
}
h=${XDG_CONFIG_HOME:-$HOME/.config}/hypr
add_line "$h/hyprland.conf" '^source = ~/.config/nessalk/settings.conf' 'source = /etc/nessalk/hypr-nvidia.conf'
add_line "$h/hyprland.lua" '^optional\(home \.\. "/.config/nessalk/current/hyprland"\)' 'optional("/etc/nessalk/hypr-nvidia")'
true
