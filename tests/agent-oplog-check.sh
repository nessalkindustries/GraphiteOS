#!/bin/bash
# Structured log of the agent's privileged operations (milestone 3, agent): graphite-agent-helper
# writes one GRAPHITE_OP JSON line per operation or refusal to the journal (syslog, LOG_AUTHPRIV),
# without changing the result. Fake syslog module; no root, no pacman.
set -u
cd "$(dirname "$0")/.." || exit 1
exec python3 - <<'PY'
import importlib.machinery, importlib.util, io, json, sys, types, contextlib
logged = []
fake = types.ModuleType("syslog")
fake.LOG_AUTHPRIV, fake.LOG_NOTICE, fake.LOG_WARNING = 80, 5, 4
fake.openlog = lambda ident, opt, fac: logged.append(("open", ident, fac))
fake.syslog = lambda pri, msg: logged.append(("msg", pri, msg))
sys.modules["syslog"] = fake
ld = importlib.machinery.SourceFileLoader("helper", "graphite/agent/graphite-agent-helper")
sp = importlib.util.spec_from_loader("helper", ld); h = importlib.util.module_from_spec(sp); ld.exec_module(h)
ok = fails = 0
def check(n, c, extra=""):
    global ok, fails
    if c: ok += 1; print("ok  ", n)
    else: fails += 1; print("FAIL", n, extra)
def call(args):
    logged.clear(); buf = io.StringIO(); code = None
    with contextlib.redirect_stdout(buf):
        try: h.main(args)
        except SystemExit as e: code = e.code
    msgs = [m for m in logged if m[0] == "msg"]
    rec = json.loads(msgs[-1][2].split(" ", 1)[1]) if msgs and msgs[-1][2].startswith("GRAPHITE_OP ") else None
    return code, buf.getvalue(), rec, msgs
code, out, rec, msgs = call(["install", "7", "linux"])
check("refused protected install is logged once", rec is not None and len(msgs) == 1, msgs)
check("record has op, id, args, ok=false and the error", rec and rec.get("op") == "install" and rec.get("id") == "7" and rec.get("args") == ["linux"] and rec.get("ok") is False and "protected" in rec.get("error", ""), rec)
check("logged to the auth facility as ident graphite-agent-helper", ("open", "graphite-agent-helper", 80) in logged)
check("refusals are WARNING priority", msgs and msgs[-1][1] == 4)
check("the result printed to the caller is unchanged", json.loads(out)["ok"] is False and code == 1)
code, out, rec, msgs = call(["bogus"])
check("usage errors are logged too", rec is not None and rec.get("ok") is False, rec)
def boom(*a): raise OSError("journal down")
fake.syslog = boom
code, out, rec, msgs = call(["install", "7", "linux"])
check("a failing journal never changes the result", code == 1 and json.loads(out)["ok"] is False)
print(f"agent-oplog-check ok={ok} fails={fails}"); sys.exit(1 if fails else 0)
PY
