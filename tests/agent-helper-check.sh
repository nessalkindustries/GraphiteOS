#!/bin/bash
# graphite-agent-helper dependency/protected/repo guards, with a stubbed pacman and snapshot (no root, no pacman needed).
# Covers: install pulling a protected or non-official dependency, reinstall (was unchecked), remove taking
# protected orphans with it. The root-only real-pacman checks stay in tests/agent-check.sh.
set -u
cd "$(dirname "$0")/.." || exit 1
exec python3 - <<'PY'
import importlib.machinery, importlib.util, io, json, shutil, sys, contextlib
loader = importlib.machinery.SourceFileLoader("helper", "graphite/agent/graphite-agent-helper")
spec = importlib.util.spec_from_loader("helper", loader); h = importlib.util.module_from_spec(spec); loader.exec_module(h)
ok = fails = 0
def check(name, cond, extra=""):
    global ok, fails
    if cond: ok += 1; print("ok  ", name)
    else: fails += 1; print("FAIL", name, extra)

calls = []
PLAN = {}      # tuple(args after -Sp ... --) -> stdout of the stubbed `pacman -Sp`
RM = {}        # pkg -> stdout of the stubbed `pacman -Rnsp`
HAVE = {"python", "mesa", "bash", "firefox"}
def fake_run(cmd, timeout=1500):
    calls.append(cmd)
    if cmd[:2] == ["pacman", "-S"]: HAVE.update(cmd[cmd.index("--") + 1:])
    if "-Si" in cmd:  return 0, "Repository      : extra\n", ""
    if "-Sp" in cmd:  return PLAN.get(tuple(cmd[cmd.index("--", 1) + 1:]), (0, "", ""))
    if "-Rnsp" in cmd: return RM.get(cmd[-1], (0, cmd[-1] + "\n", ""))
    if "-Qi" in cmd:  return 0, "Required By    : None\n", ""
    if "-Qqe" in cmd: return 0, "", ""
    return 0, "", ""
h.run = fake_run
h.installed = lambda: set(HAVE)
h.snapshot = lambda d: (calls.append(["SNAPSHOT"]) or 7)
shutil.disk_usage = lambda p: type("U", (), {"free": 100 << 30})()

BASE = set(HAVE)
def call(*args, extra=()):
    HAVE.clear(); HAVE.update(BASE | set(extra)); calls.clear(); buf = io.StringIO()
    with contextlib.redirect_stdout(buf):
        try: h.main(list(args)); code = None
        except SystemExit as e: code = e.code
    line = buf.getvalue().strip().splitlines()[-1] if buf.getvalue().strip() else "{}"
    return json.loads(line), code
def changed():   # did anything run that modifies the system (pacman -S/-R/-D after the dry-run queries)?
    return any(c[:1] == ["pacman"] and any(a in c for a in ("-S", "-Rns", "-Rn", "-D")) and "-Sp" not in c and "-Rnsp" not in c and "-Si" not in c for c in calls)

# install
PLAN[("vlc",)] = (0, "extra/vlc\nextra/libass\n", "")
r, c = call("install", "1", "vlc"); check("install: plain package with official deps goes ahead", r.get("ok") and changed() and ["SNAPSHOT"] in calls, r)
PLAN[("vlc",)] = (0, "extra/vlc\nextra/pipewire\n", "")
r, c = call("install", "1", "vlc"); check("install: a dependency that is a protected package (pipewire) is refused before the snapshot", not r["ok"] and "protected" in r["error"] and "pipewire" in r["error"] and not changed() and ["SNAPSHOT"] not in calls, r)
PLAN[("vlc",)] = (0, "extra/vlc\ngraphite/graphite-config\n", "")
r, c = call("install", "1", "vlc"); check("install: a dependency from the [graphite] repo is refused", not r["ok"] and not changed(), r)
PLAN[("vlc",)] = (0, "extra/vlc\ncustom/foo\n", "")
r, c = call("install", "1", "vlc"); check("install: a dependency from an unknown repo is refused", not r["ok"] and "custom" in r["error"] and not changed(), r)
PLAN[("vlc",)] = (1, "", "error: target not found: vlc\n")
r, c = call("install", "1", "vlc"); check("install: unresolvable plan fails closed", not r["ok"] and not changed(), r)
PLAN[("linux-zen",)] = (0, "extra/linux-zen\n", "")
r, c = call("install", "1", "linux-zen"); check("install: protected package itself still refused", not r["ok"] and "protected" in r["error"], r)

# reinstall (undo of remove): used to skip every check
PLAN[("vlc",)] = (0, "extra/vlc\n", "")
r, c = call("reinstall", "1", "--deps", "libass", "vlc"); check("reinstall: normal app goes ahead", r.get("ok") and changed(), r)
r, c = call("reinstall", "1", "--deps", "-", "linux-zen"); check("reinstall: protected target refused", not r["ok"] and "protected" in r["error"] and not changed(), r)
r, c = call("reinstall", "1", "--deps", "mesa", "vlc"); check("reinstall: protected name in --deps refused (no -D --asdeps on it)", not r["ok"] and "protected" in r["error"] and not changed(), r)
PLAN[("evil",)] = (0, "extra/evil\nextra/systemd\n", "")
r, c = call("reinstall", "1", "--deps", "-", "evil"); check("reinstall: pulling a protected dependency refused", not r["ok"] and "systemd" in r["error"] and not changed(), r)
PLAN[("aur-thing",)] = (0, "graphite/aur-thing\n", "")
r, c = call("reinstall", "1", "--deps", "-", "aur-thing"); check("reinstall: package from a non-official repo refused", not r["ok"] and not changed(), r)

# remove
r, c = call("remove", "1", "vlc", extra=["vlc"]); check("remove: leaf app with no protected orphans goes ahead", r.get("ok") and changed(), r)
RM["vlc"] = (0, "vlc\nlibass\npython\n", "")
r, c = call("remove", "1", "vlc", extra=["vlc"]); check("remove: would also remove a protected orphan (python) -> refused", not r["ok"] and "python" in r["error"] and not changed() and ["SNAPSHOT"] not in calls, r)
check("uninstall behaviour unchanged: protected still refused", call("uninstall", "1", "mesa")[0].get("ok") is False)

print(f"agent-helper-check ok={ok} fails={fails}"); sys.exit(1 if fails else 0)
PY
