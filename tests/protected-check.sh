#!/bin/bash
# One shared protected-package list (milestone 3, security 1c): /usr/share/graphite/protected-packages
# is shipped by graphite-config and read by graphite-agent, its root helper (only if root-owned and
# not group/other-writable) and graphite doctor/update. The built-in copies equal the file (no drift)
# and the agent uses the union, so a missing or edited file never weakens it. No root, no pacman.
set -u
cd "$(dirname "$0")/.." || exit 1
ok=0 fails=0; pass() { echo "ok   $1"; ok=$((ok+1)); }; fail() { echo "FAIL $1"; fails=$((fails+1)); }
L=graphite/system/usr/share/graphite/protected-packages
[[ -s $L ]] && pass "shared list exists" || fail "no $L"
grep -q 'protected-packages" "$share/protected-packages"' graphite/pkgs/graphite-config/PKGBUILD && pass "graphite-config installs it to /usr/share/graphite" || fail "PKGBUILD does not install the list"
for p in linux systemd pacman sudo graphite-keyring archlinux-keyring glibc; do
  grep -qx "$p\|$p\*\|graphite\*" "$L" || { [[ $p == linux || $p == systemd || $p == pacman ]] && grep -qx "$p\*" "$L"; } || fail "$p not in the list"
done; pass "kernel, systemd, pacman, sudo, keyrings, glibc are listed"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
python3 - "$L" "$T" <<'PY' || fails=$((fails+1))
import sys, os, fnmatch, importlib.machinery, importlib.util
L, T = sys.argv[1], sys.argv[2]
pats = [l.strip() for l in open(L) if l.strip() and not l.startswith("#")]
def load(path, name):
    os.environ["GRAPHITE_PROTECTED_FILE"] = os.path.join(T, name)
    ld = importlib.machinery.SourceFileLoader(name, path); sp = importlib.util.spec_from_loader(name, ld)
    m = importlib.util.module_from_spec(sp); ld.exec_module(m); return m
bad = 0
def check(n, c):
    global bad
    print(("ok   " if c else "FAIL ") + n); bad += (not c)
probe = ["linux", "linux-zen", "systemd-libs", "pacman", "sudo", "graphite-keyring", "archlinux-keyring", "glibc",
         "intel-ucode", "linux-firmware", "firefox", "htop", "gimp", "nvidia-open", "python"]
open(os.path.join(T, "extra"), "w").write("# x\nfirefox\n")
open(os.path.join(T, "empty"), "w").write("")
a = load("graphite/agent/graphite-agent", "missing")
check("agent built-in list == shared file (same answers)", all(bool(a.PROTECTED.match(p)) == any(fnmatch.fnmatchcase(p, g) for g in pats) for p in probe))
h = load("graphite/agent/graphite-agent-helper", "missing")
check("helper built-in list == shared file", all(bool(h.PROTECTED.match(p)) == any(fnmatch.fnmatchcase(p, g) for g in pats) for p in probe))
a2 = load("graphite/agent/graphite-agent", "extra")
check("agent reads the shared file (an added entry is protected)", a2.PROTECTED.match("firefox") and a2.PROTECTED.match("linux"))
a3 = load("graphite/agent/graphite-agent", "empty")
check("an empty file does not unprotect anything", a3.PROTECTED.match("sudo") and a3.PROTECTED.match("pacman"))
h2 = load("graphite/agent/graphite-agent-helper", "extra")
check("helper ignores a list file not owned by root", (os.getuid() == 0) or not h2.PROTECTED.match("firefox"))
check("helper loader requires root-owned file", "need_root=True" in open("graphite/agent/graphite-agent-helper").read())
sys.exit(1 if bad else 0)
PY
# graphite doctor/update use the same file through protected_orphans
mkdir -p "$T/bin"; printf '#!/bin/sh\n[ "$1" = -Qdtq ] && printf "firefox\\nlinux-zen\\nsudo\\n"\nexit 0\n' > "$T/bin/pacman"; chmod +x "$T/bin/pacman"
out=$(PATH="$T/bin:$PATH" GRAPHITE_PROTECTED_FILE=$L bash -c "source <(sed -n '/^protected_orphans() {/,/^}/p' graphite/bin/graphite); protected_orphans" | tr '\n' ' ')
[[ $out == "linux-zen sudo " ]] && pass "protected_orphans finds protected orphans from the shared list" || fail "protected_orphans: [$out]"
grep -q 'check "no protected system package is a removable orphan' graphite/bin/graphite && pass "graphite doctor checks it" || fail "doctor check missing"
sed -n '/^update() {/,/^}/p' graphite/bin/graphite | grep -q protected_orphans && pass "graphite update reports it" || fail "update does not use it"
echo "protected-check ok=$ok fails=$fails"; exit $((fails>0))
