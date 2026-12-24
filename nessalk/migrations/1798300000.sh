#!/usr/bin/env bash
# Migrate user configuration and state from pre-rename GraphiteOS paths to NessalkOS paths.
# Safe and idempotent: never overwrites existing files under ~/.config/nessalk or ~/.local/share/nessalk.
set -euo pipefail

migrate_tree() {
  local old=$1 new=$2
  [[ -d "$old" ]] || return 0
  mkdir -p "$new"
  cp -an "$old"/. "$new"/ 2>/dev/null || true
}

migrate_tree "$HOME/.config/graphite" "$HOME/.config/nessalk"
migrate_tree "$HOME/.local/share/graphite" "$HOME/.local/share/nessalk"
migrate_tree "$HOME/.local/state/graphite" "$HOME/.local/state/nessalk"

# Migrate user-level Quickshell configs if present
for d in bar firstboot installer settings store welcome; do
  migrate_tree "$HOME/.config/quickshell/graphite-$d" "$HOME/.config/quickshell/nessalk-$d"
done
