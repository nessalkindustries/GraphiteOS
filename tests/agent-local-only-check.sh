#!/bin/bash
# Graphite Agent privacy lock (milestone 3, agent): while /etc/graphite/agent-local-only exists,
# no question goes to the cloud even with the Grok tier on, "cloud on" is refused, and status
# reports blocked. Offline: temp data dir, fake key file, no network.
set -u
cd "$(dirname "$0")/.." || exit 1
ok=0 fails=0; pass() { echo "ok   $1"; ok=$((ok+1)); }; fail() { echo "FAIL $1"; fails=$((fails+1)); }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export HOME=$T/home XDG_CONFIG_HOME=$T/home/.config GRAPHITE_AGENT_DATA=$T/data GRAPHITE_AGENT_SOCK=$T/a.sock
export GRAPHITE_AGENT_LOCAL_ONLY_FILE=$T/agent-local-only GRAPHITE_AGENT_SHARE=$PWD/graphite/agent
mkdir -p "$T/home/.config" "$T/bin"; printf '#!/bin/sh\nexit 1\n' > "$T/bin/secret-tool"; chmod +x "$T/bin/secret-tool"; export PATH=$T/bin:$PATH
A=graphite/agent/graphite-agent
printf 'xai-test-0000000000000000000000000000\n' | python3 "$A" cloud key >/dev/null 2>&1
python3 "$A" cloud on >/dev/null 2>&1 && pass "without the lock: cloud on works (key present)" || fail "cloud on without lock"
touch "$GRAPHITE_AGENT_LOCAL_ONLY_FILE"
out=$(python3 "$A" cloud status --json 2>&1)
python3 -c 'import json,sys; d=json.loads(sys.argv[1]); sys.exit(0 if d.get("blocked") is True and d["enabled"] is False else 1)' "$out" 2>/dev/null && pass "status: blocked true, enabled false (even though the user turned it on)" || fail "status: $out"
cp "$A" "$T/ga.py"
python3 - "$T" <<'PY' && pass "a question is never routed to the cloud while locked (with the reason)" || fail "cloud_backend not blocked"
import sys; sys.path.insert(0, sys.argv[1]); import ga
c, why = ga.cloud_backend(ga.Store(), False)
sys.exit(0 if c is None and why and "blocked" in why else 1)
PY
python3 "$A" cloud off >/dev/null 2>&1
out=$(python3 "$A" cloud on 2>&1); rc=$?
[[ $rc != 0 && $out == *"blocked"* ]] && pass "cloud on is refused while locked" || fail "cloud on while locked: rc=$rc $out"
grep -q 'agent-local-only' docs/agent.md && pass "documented in docs/agent.md" || fail "docs"
echo "agent-local-only-check ok=$ok fails=$fails"; exit $((fails>0))
