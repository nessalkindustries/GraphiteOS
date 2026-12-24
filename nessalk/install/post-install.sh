# shellcheck shell=bash
# Fresh setups already have the current configs: mark every migration as done
# for this user, so `nessalk update` only runs newer ones.
migrate=$(command -v nessalk-migrate || echo "$NESSALK_PATH/bin/nessalk-migrate")
as_user "$migrate" --mark-all-done
