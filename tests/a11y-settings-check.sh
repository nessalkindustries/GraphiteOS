#!/bin/bash
# Accessibility settings (milestone 3, desktop): graphite settings text_scale / high_contrast are
# validated, stored in settings.conf with the other keys, and applied through the standard GNOME
# interface keys (stub gsettings); Hyprland is not reloaded for them. No compositor needed.
set -u
cd "$(dirname "$0")/.." || exit 1
ok=0 fails=0; pass() { echo "ok   $1"; ok=$((ok+1)); }; fail() { echo "FAIL $1"; fails=$((fails+1)); }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
S=graphite/bin/graphite-settings
mkdir -p "$T/bin" "$T/home"
printf '#!/bin/sh\necho "gsettings $*" >> "%s/log"\n' "$T" > "$T/bin/gsettings"
printf '#!/bin/sh\necho "hyprctl $*" >> "%s/log"\necho ok\n' "$T" > "$T/bin/hyprctl"
printf '#!/bin/sh\necho conf\n' > "$T/bin/graphite-hypr-config"; chmod +x "$T/bin"/*
gs() { HOME=$T/home PATH=$T/bin:$PATH bash "$S" "$@" 2>&1; }
gs keys | grep -qx text_scale && gs keys | grep -qx high_contrast && pass "keys lists text_scale and high_contrast" || fail "keys: $(gs keys | tr '\n' ' ')"
[[ $(gs get text_scale) == 1 && $(gs get high_contrast) == false ]] && pass "defaults: text_scale 1, high_contrast false" || fail "defaults"
: > "$T/log"; out=$(gs set text_scale 1.25)
[[ $out == "text_scale=1.25" ]] && grep -qx "gsettings set org.gnome.desktop.interface text-scaling-factor 1.25" "$T/log" && pass "text_scale 1.25 applied via text-scaling-factor" || fail "text_scale: $out $(cat "$T/log")"
! grep -q hyprctl "$T/log" && pass "no Hyprland reload for accessibility keys" || fail "hyprctl called"
: > "$T/log"; gs set high_contrast true >/dev/null && grep -qx "gsettings set org.gnome.desktop.a11y.interface high-contrast true" "$T/log" && pass "high_contrast true applied via a11y high-contrast" || fail "contrast: $(cat "$T/log")"
grep -q '^# graphite: text_scale = 1.25$' "$T/home/.config/graphite/settings.conf" && grep -q '^# graphite: high_contrast = true$' "$T/home/.config/graphite/settings.conf" && pass "both stored in settings.conf" || fail "not stored"
[[ $(gs get text_scale) == 1.25 ]] && grep -q '^# graphite: kb_layout = us$' "$T/home/.config/graphite/settings.conf" && pass "values persist and other settings are kept" || fail "persist"
! gs set text_scale 9 >/dev/null && ! gs set text_scale '1;rm' >/dev/null && ! gs set high_contrast yes >/dev/null && pass "bad values refused" || fail "bad value accepted"
gs get | grep -qx 'text_scale=1.25' && pass "get lists them" || fail "get all"
echo "a11y-settings-check ok=$ok fails=$fails"; exit $((fails>0))
