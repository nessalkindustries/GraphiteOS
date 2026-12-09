#!/bin/bash
echo "Graphite Agent panel: float + centre window rule for existing Hyprland configs"
# The restyled panel is a normal window titled "Graphite Agent"; without this rule an existing
# ~/.config/hypr config tiles it (maximised). Fresh installs already get the rule from the
# shipped template/skel. Only adds the rule to a file that does not mention the panel yet
# (idempotent: looks for the rule's title regex), right after the Picture-in-Picture float rule, else at the end of the file.
# Nothing else in the user's config is touched.
add_rule() {   # add_rule FILE ANCHOR_REGEX COMMENT RULE
  local f=$1 anchor=$2 comment=$3 rule=$4 tmp
  [[ -f $f ]] || return 0
  grep -Fq '(Graphite Agent)' "$f" && return 0   # the rule's title regex; the keybind comment says "Graphite Agent ("
  tmp=$(mktemp "$f.XXXXXX") || return 0
  if grep -Eq "$anchor" "$f"; then
    awk -v a="$anchor" -v c="$comment" -v r="$rule" '{ print } !done && $0 ~ a { print c; print r; done = 1 }' "$f" > "$tmp"
  else
    { cat "$f"; [[ -z $(tail -c1 "$f") ]] || echo; printf '%s\n%s\n' "$comment" "$rule"; } > "$tmp"
  fi
  chmod --reference="$f" "$tmp" 2>/dev/null || chmod 644 "$tmp"
  mv -f "$tmp" "$f"   # one atomic rename: Hyprland never sees a half-written config
  echo "  added the Graphite Agent rule to ${f/#$HOME/~}"
}
h=${XDG_CONFIG_HOME:-$HOME/.config}/hypr
add_rule "$h/hyprland.lua" 'name = "float-pip"' \
  '-- Graphite Agent panel: a floating, centred window (no title bar: Qt decorations are off above)' \
  'hl.window_rule({ name = "float-agent", match = { title = "^(Graphite Agent)$" }, float = true, center = true })'
add_rule "$h/hyprland.conf" 'Picture-in-Picture' \
  '# Graphite Agent panel: a floating, centred window (no title bar: Qt decorations are off above)' \
  'windowrule = float on, center on, match:title ^(Graphite Agent)$'
true
