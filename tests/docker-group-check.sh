#!/bin/bash
# shellcheck disable=SC2034  # OUT is read inside check() strings (eval)
# Installer docker-group check (no VM). docker group membership is root without a password,
# so graphite/install/system.sh adds it only with --docker-group / GRAPHITE_DOCKER_GROUP=1
# and never removes an existing membership. Runs system.sh against stub commands.
set -u
R=$(cd "$(dirname "$0")/.." && pwd); ok=0; fails=0
pass() { echo "ok   $1"; ok=$((ok+1)); }
fail() { echo "FAIL $1"; fails=$((fails+1)); }
check() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; mkdir "$T/bin"
for c in systemctl usermod gpasswd; do printf '#!/bin/sh\necho "%s $*" >> "$STUB_LOG"\n' "$c" > "$T/bin/$c"; done
printf '#!/bin/sh\n[ "$1" = "-nG" ] && { echo "$STUB_GROUPS"; exit 0; }\nexec /usr/bin/id "$@"\n' > "$T/bin/id"
printf '#!/bin/sh\necho ext4\n' > "$T/bin/findmnt"; printf '#!/bin/sh\nexit 1\n' > "$T/bin/mountpoint"
chmod +x "$T"/bin/*

run() {   # run <DOCKER_GROUP> <STUB_GROUPS> <PROFILE>  -> sets LOG, OUT
  LOG=$T/log; : > "$LOG"
  OUT=$(PATH="$T/bin:$PATH" STUB_LOG="$LOG" STUB_GROUPS="$2" LIVE=0 PROFILE=${3:-full} TARGET_USER=tester DOCKER_GROUP=$1 \
        bash -c 'source "$1/graphite/install/helpers.sh"; source "$1/graphite/install/system.sh"' _ "$R" 2>&1)
}

run 0 "tester wheel" full
check "default: user is NOT added to the docker group" '! grep -q "usermod -aG docker" "$LOG"'
check "default: gamemode and realtime groups still added" 'grep -q "usermod -aG gamemode tester" "$LOG" && grep -q "usermod -aG realtime tester" "$LOG"'
check "default: docker.service still enabled on the full profile" 'grep -q "systemctl enable docker.service" "$LOG"'
check "default: nothing removes group membership" '! grep -q "^gpasswd" "$LOG"'

run 1 "tester wheel" full
check "--docker-group: user is added to the docker group" 'grep -q "usermod -aG docker tester" "$LOG"'

run 0 "tester wheel docker" full
check "existing member, default: membership kept (no gpasswd/usermod -G change)" '! grep -qE "^gpasswd|usermod -G " "$LOG" && ! grep -q "usermod -aG docker" "$LOG"'
check "existing member, default: says it was kept and how to remove it" 'grep -q "already in the docker group (kept" <<<"$OUT"'

run 0 "tester wheel" desktop
check "desktop profile: no docker group, docker.service not enabled" '! grep -q "docker" "$LOG"'

check "install.sh accepts --docker-group and documents it" 'bash "$R/graphite/install.sh" --help | grep -q -- "--docker-group"'
check "install.sh exports DOCKER_GROUP to the phases" 'grep -q "export .*DOCKER_GROUP" "$R/graphite/install.sh"'
check "graphite-iso-install has --docker-group and forwards it to install.sh" 'grep -q -- "--docker-group) DOCKER_GROUP=1" "$R/graphite/bin/graphite-iso-install" && grep -q "ARGS+=(--docker-group)" "$R/graphite/bin/graphite-iso-install"'
check "system.sh has no unconditional docker group loop" '! grep -nE "for g in .*docker" "$R/graphite/install/system.sh"'
check "graphite doctor notes docker group membership without failing" 'grep -q "you are in the docker group" "$R/graphite/bin/graphite"'

echo "docker-group-check ok=$ok fails=$fails"; exit $((fails>0))
