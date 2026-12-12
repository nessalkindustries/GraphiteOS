#!/bin/bash
# Graphite Agent local model switching (milestone 3, agent): model list/use/default, the choice is
# what 'serve' runs, bad names and files outside the model dirs are refused, a vanished choice falls
# back to the pinned default. Offline: fake llama-server, empty model files.
set -u
cd "$(dirname "$0")/.." || exit 1
ok=0 fails=0; pass() { echo "ok   $1"; ok=$((ok+1)); }; fail() { echo "FAIL $1"; fails=$((fails+1)); }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
A=graphite/agent/graphite-agent
m=$(sed -n 's/^MODEL_FILE = "\(.*\)"$/\1/p' "$A")
export HOME=$T/home XDG_CONFIG_HOME=$T/home/.config XDG_RUNTIME_DIR=$T/run GRAPHITE_AGENT_SYSTEM_MODELS=$T/sys GRAPHITE_AGENT_NO_START=1
mkdir -p "$T/sys" "$T/home/.local/share/graphite-agent/models" "$T/fake" "$T/run"; chmod 700 "$T/run"
: > "$T/sys/$m"; : > "$T/home/.local/share/graphite-agent/models/tiny-1b.gguf"; : > "$T/evil.gguf"
printf '#!/bin/sh\necho "$@"\n' > "$T/fake/llama-server"; chmod +x "$T/fake/llama-server"
srv() { PATH=$T/fake:$PATH python3 "$A" serve 2>&1; }
[[ $(srv) == "-m $T/sys/$m "* ]] && pass "no choice: serve runs the pinned default" || fail "default: $(srv)"
out=$(python3 "$A" model list --json 2>&1)
python3 -c 'import json,sys; d=json.loads(sys.argv[1]); n={x["name"]:x for x in d}; sys.exit(0 if "tiny-1b.gguf" in n and n[sys.argv[2]]["active"] and n[sys.argv[2]]["default"] else 1)' "$out" "$m" && pass "model list shows both dirs, default active" || fail "list: $out"
python3 "$A" model use tiny-1b.gguf >/dev/null 2>&1 && [[ $(srv) == "-m $T/home/.local/share/graphite-agent/models/tiny-1b.gguf "* ]] && pass "model use: serve runs the chosen model" || fail "use: $(srv)"
! python3 "$A" model use "../../evil.gguf" >/dev/null 2>&1 && ! python3 "$A" model use "$T/evil.gguf" >/dev/null 2>&1 && pass "paths outside the model dirs are refused" || fail "path accepted"
! python3 "$A" model use nothere.gguf >/dev/null 2>&1 && ! python3 "$A" model use 'x;rm.gguf' >/dev/null 2>&1 && pass "unknown or odd names are refused" || fail "bad name accepted"
[[ $(cat "$XDG_CONFIG_HOME/graphite/agent-model") == tiny-1b.gguf ]] && pass "refused names don't change the choice" || fail "choice changed"
rm "$T/home/.local/share/graphite-agent/models/tiny-1b.gguf"
[[ $(srv) == "-m $T/sys/$m "* ]] && pass "a vanished choice falls back to the default" || fail "fallback: $(srv)"
echo '../../evil.gguf' > "$XDG_CONFIG_HOME/graphite/agent-model"
[[ $(srv) == "-m $T/sys/$m "* ]] && pass "a tampered choice file is ignored" || fail "tampered: $(srv)"
python3 "$A" model default >/dev/null 2>&1 && [[ ! -e $XDG_CONFIG_HOME/graphite/agent-model ]] && pass "model default clears the choice" || fail "default"
echo "agent-model-check ok=$ok fails=$fails"; exit $((fails>0))
