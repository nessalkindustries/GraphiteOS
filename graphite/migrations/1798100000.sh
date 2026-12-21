#!/bin/bash
# Encrypted backups: the Settings app gets a Backups page (graphite-backup + restic, daily user timer).
# An unedited Settings window from an earlier release is replaced (with a .bak); an edited one is kept
# and the new version is written next to it as shell.qml.graphite-new.
echo "Graphite Settings: Backups page (encrypted backups)"
new=/etc/skel/.config/quickshell/graphite-settings/shell.qml
f=$HOME/.config/quickshell/graphite-settings/shell.qml
# sha256 of every Settings shell.qml shipped before this change
defaults="000143e1e3c12057b9280406c7b940faa3f3331df574057511dec7bf41d3b133 168194759c8d2710238ef3a4748764a913ba2c73e827b7080f91fba9befefd28 1948d5276c2b7d1495b534d796c7a1827197da1e4f1873afd36ca517d6bed145 2666864c7ffa04d3db9358ffba0b7ed36592461ccc6cbcfcf2a89d0658516b46 5e6da3c4c8dd6b758c49f4d53951e9b8b4ebecd1fc5d4030c0924b09fa4541da 88d5b13cf862a318700d7e65835cead779f6d9fd15ae33919ccaecc04d9923ae"
mkdir -p "${f%/*}"
if [[ ! -f $f ]]; then [[ -f $new ]] && install -m644 "$new" "$f"
elif [[ -f $new ]] && ! cmp -s "$new" "$f"; then
  if [[ " $defaults " == *" $(sha256sum < "$f" | cut -c1-64) "* ]]; then cp -f "$f" "$f.bak"; install -m644 "$new" "$f"
  else install -m644 "$new" "$f.graphite-new"; echo "  kept your edited $f; new default in $f.graphite-new"; fi
fi
true
