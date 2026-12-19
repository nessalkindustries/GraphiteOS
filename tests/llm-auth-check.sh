#!/usr/bin/env bash
# The local llama-server requires an API key (milestone 3, security 1a): 'graphite-agent serve'
# writes a fresh random key to a 0600 file in a 0700 dir and passes --api-key-file (the key is
# never in argv); the client sends it as a Bearer header; a server that refuses (401) gives a
# clear error; a key file that isn't private is ignored. Offline: fake llama-server + mock server.
# shellcheck disable=SC2015
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
A=graphite/agent/graphite-agent
okn=0 fails=0; ok() { echo "ok   $1"; okn=$((okn+1)); }; bad() { echo "FAIL $1"; fails=$((fails+1)); }
t=$(mktemp -d); mock=""; trap 'kill $mock 2>/dev/null; rm -rf "$t"' EXIT
m=$(sed -n 's/^MODEL_FILE = "\(.*\)"$/\1/p' "$A")
mkdir -p "$t/fake" "$t/sys" "$t/home"; : > "$t/sys/$m"
printf '#!/bin/sh\necho "$@"\n' > "$t/fake/llama-server"; chmod +x "$t/fake/llama-server"
export XDG_RUNTIME_DIR=$t/run; mkdir -m 700 "$XDG_RUNTIME_DIR"
a=$(HOME=$t/home PATH=$t/fake:$PATH GRAPHITE_AGENT_SYSTEM_MODELS=$t/sys python3 "$A" serve -t 4 2>&1)
K=$t/run/graphite-llm/key
[[ $a == *"--api-key-file $K"* ]] && ok "serve passes --api-key-file (runtime dir)" || bad "no --api-key-file: $a"
[[ -s $K ]] && [[ $(stat -c %a "$K") == 600 && $(stat -c %a "$t/run/graphite-llm") == 700 ]] && ok "key file 0600 in a 0700 dir" || bad "key perms: $(stat -c %a "$K" "$t/run/graphite-llm" 2>&1)"
key=$(cat "$K" 2>/dev/null); klen=$(printf %s "$key" | wc -c)
[[ $klen -ge 32 ]] && ok "key is long and random ($klen chars)" || bad "key too short: $klen"
[[ -n $key && $a != *"$key"* ]] && ok "the key itself is not on llama-server's command line" || bad "key in argv"
[[ $a == *"--host 127.0.0.1 --port 8081 "* ]] && ok "still bound to 127.0.0.1 only" || bad "host: $a"
HOME=$t/home PATH=$t/fake:$PATH GRAPHITE_AGENT_SYSTEM_MODELS=$t/sys python3 "$A" serve >/dev/null 2>&1
[[ $(cat "$K") != "$key" ]] && ok "each start writes a new key" || bad "key not rotated"
key=$(cat "$K")
# mock llama-server that enforces the key like llama-server --api-key-file does (/health stays public)
cat > "$t/mock.py" <<'PY'
import json, sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
key = open(sys.argv[2]).read().strip()
class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        self.send_response(200); self.end_headers(); self.wfile.write(b'{"status":"ok"}')
    def do_POST(self):
        self.rfile.read(int(self.headers["Content-Length"]))
        if self.headers.get("Authorization") != "Bearer " + key:
            self.send_response(401); self.end_headers(); self.wfile.write(b'{"error":"Invalid API Key"}'); return
        self.send_response(200); self.send_header("Content-Type", "text/event-stream"); self.end_headers()
        self.wfile.write(b'data: ' + json.dumps({"choices": [{"delta": {"content": "AUTHED"}}]}).encode() + b'\n\ndata: [DONE]\n\n')
ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
PY
port=$((20000 + RANDOM % 20000)); python3 "$t/mock.py" "$port" "$K" & mock=$!
for _ in $(seq 50); do curl -sf "127.0.0.1:$port/health" >/dev/null && break; sleep 0.1; done
ask() { HOME=$t/home GRAPHITE_AGENT_DATA=$t/data GRAPHITE_AGENT_SOCK=$t/run/a.sock GRAPHITE_AGENT_SHARE=$PWD/graphite/agent GRAPHITE_AGENT_LLM=http://127.0.0.1:$port GRAPHITE_AGENT_NO_START=1 GRAPHITE_AGENT_SYSTEM_MODELS=$t/sys python3 "$A" ask --jsonl "$@" 2>&1; }
out=$(ask hello)
grep -q AUTHED <<<"$out" && ok "the agent answers through a key-protected server" || bad "agent with key: $out"
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST -H 'Content-Type: application/json' -d '{"messages":[]}' "127.0.0.1:$port/v1/chat/completions")
[[ $code == 401 ]] && ok "another local process without the key is refused (HTTP $code)" || bad "no-key request got $code"
! grep -q "$key" <<<"$out" && ! grep -rqs "$key" "$t/data" && ok "the key is not in the agent's output or data" || bad "key leaked"
chmod 644 "$K"; out=$(ask hello)
! grep -q AUTHED <<<"$out" && grep -q "refused the request" <<<"$out" && ok "a key file readable by others is ignored, and a 401 gives a clear error" || bad "world-readable key used or unclear error: $out"
echo "llm-auth-check ok=$okn fails=$fails"
[[ $fails == 0 ]]
