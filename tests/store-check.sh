#!/bin/bash
# Graphite Store (Quickshell app store): catalog schema + strict package validation, the JSON
# backend (catalog, bundles, search, plan, install/remove --dry-run), mocked pacman/flatpak/snapper/
# pkexec runs (snapshot before install, abort when the snapshot fails), launcher + `graphite store`,
# structural QML checks (Design 3 light/dark logo, theme tokens, confirmation dialog), the .desktop
# entry and packaging. No root, no network, no compositor needed.
set -u
cd "$(dirname "$0")/.." || exit 1
ok=0 fails=0; pass() { echo "ok   $1"; ok=$((ok+1)); }; fail() { echo "FAIL $1"; fails=$((fails+1)); }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
B=$PWD/graphite/bin/graphite-store-backend
CAT=graphite/assets/store/catalog.json

# ---- catalog schema + validation
python3 - "$CAT" <<'PY' && pass "catalog: valid JSON, every entry has id/name/summary/category/source/package/icon/description" || fail "catalog schema"
import json, sys
d = json.load(open(sys.argv[1]))
need = {"id", "name", "summary", "category", "source", "package", "icon", "description"}
cats = {"Browsers & Comms", "Development", "Gaming", "Creative", "Utilities"}
assert d["categories"] == ["Featured", "Bundles", "Browsers & Comms", "Development", "Gaming", "Creative", "Utilities"]
ids = set()
for a in d["apps"]:
    assert need <= set(a), a
    assert a["category"] in cats, a
    assert a["source"] in ("pacman", "flatpak"), a
    assert a["id"] not in ids; ids.add(a["id"])
assert len(d["apps"]) >= 40
assert sum(1 for a in d["apps"] if a.get("featured")) >= 3
assert {a["source"] for a in d["apps"]} == {"pacman", "flatpak"}
PY
python3 - "$CAT" <<'PY' && pass "catalog: every package/app id matches the strict pacman/Flatpak regex (no leading -, no ..)" || fail "catalog package regex"
import json, re, sys
d = json.load(open(sys.argv[1]))
pk = re.compile(r"\A[a-z0-9@._+-]+\Z"); fp = re.compile(r"\A[A-Za-z0-9_.-]+\.[A-Za-z0-9_.-]+\Z")
def good(src, p):
    if p.startswith(("-", ".")) or ".." in p: return False
    return bool((pk if src == "pacman" else fp).match(p))
for a in d["apps"]:
    assert good(a["source"], a["package"]), a
    assert re.match(r"\A[a-z0-9][a-z0-9-]*\Z", a["id"]), a
for b in d["bundles"]:
    for p in b["packages"]:
        assert good(p["source"], p["package"]), p
PY
python3 - "$CAT" <<'PY' && pass "bundles: Gaming (steam lutris mangohud gamemode discord + graphite-gaming libs), Developer, Creator" || fail "bundles content"
import json, sys
d = json.load(open(sys.argv[1]))
b = {x["id"]: [p["package"] for p in x["packages"]] for x in d["bundles"]}
assert set(b) == {"bundle-gaming", "bundle-developer", "bundle-creator"}
for p in ["steam", "lutris", "mangohud", "gamemode", "discord"]: assert p in b["bundle-gaming"], p
for p in ["lib32-mangohud", "lib32-gamemode", "wine", "winetricks", "gamescope"]: assert p in b["bundle-gaming"], p
assert b["bundle-developer"] == ["code", "docker", "docker-compose", "git", "ripgrep", "fd", "lazygit", "tmux"]
assert b["bundle-creator"] == ["obs-studio", "gimp", "inkscape", "blender", "kdenlive", "audacity"]
PY
python3 - "$CAT" graphite/packages/gaming.txt <<'PY' && pass "Gaming bundle matches graphite/packages/gaming.txt (graphite-gaming)" || fail "gaming bundle vs gaming.txt"
import json, sys
d = json.load(open(sys.argv[1]))
g = {l.split("#")[0].strip() for l in open(sys.argv[2]) if l.split("#")[0].strip()}
b = [p["package"] for x in d["bundles"] if x["id"] == "bundle-gaming" for p in x["packages"]]
for p in b:
    if p != "discord": assert p in g, p
PY

# ---- mocks
M="$T/bin"; mkdir -p "$M" "$T/home" "$T/snap"
LOG="$T/log"
mk() { printf '#!/bin/bash\n%s\n' "$2" > "$M/$1"; chmod +x "$M/$1"; }
mk pacman 'echo "pacman $*" >> "$MOCK_LOG"
case "$1" in
  -Qq) if [[ -n ${2:-} ]]; then grep -qx -- "$2" "$MOCK_PK" && exit 0 || exit 1; fi; cat "$MOCK_PK" ;;
  -Ss) printf "extra/blender 4.3-1%s\n    3D creation suite\nextra/blender-doc 4.3-1\n    docs\nmultilib/steam 1.0-1 [installed]\n    game store\n" "$(grep -qx blender "$MOCK_PK" && echo " [installed]")" ;;
  -Si) [[ ${!#} == blender || ${!#} == steam || ${!#} == htop ]] && exit 0 || exit 1 ;;
  -S) [[ -n ${MOCK_PACMAN_FAIL:-} ]] && { echo "error: failed to commit transaction" >&2; exit 1; }
      for p in "${@:2}"; do [[ $p == -* ]] || echo "$p" >> "$MOCK_PK"; done ;;
  -Rs) for p in "${@:2}"; do [[ $p == -* ]] || sed -i "/^$p\$/d" "$MOCK_PK"; done ;;
esac'
mk flatpak 'echo "flatpak $*" >> "$MOCK_LOG"
case "$1" in
  list) cat "$MOCK_FP" ;;
  remotes) [[ -n ${MOCK_FLATHUB:-} ]] && echo flathub ;;
  search) printf "com.spotify.Client\tSpotify\tmusic\norg.blender.Blender\tBlender\t3D\n" ;;
  install) echo "${@: -1}" >> "$MOCK_FP" ;;
  uninstall) sed -i "/^${@: -1}$/d" "$MOCK_FP" ;;
  remote-add) ;;
esac'
mk snapper 'echo "snapper $*" >> "$MOCK_LOG"
if [[ "$*" == *" create "* ]]; then
  [[ -n ${MOCK_SNAP_FAIL:-} ]] && { echo "IO error" >&2; exit 1; }
  n=$(( $(cat "$MOCK_SNAPN") + 1 )); echo "$n" > "$MOCK_SNAPN"; echo "$n" >> "$MOCK_SNAPS"; echo "$n"; exit 0
fi
cat "$MOCK_SNAPS"'
mk pkexec 'echo "pkexec $*" >> "$MOCK_LOG"
[[ -n ${MOCK_PKEXEC_DENY:-} ]] && exit 126
exec "$@"'
printf '42\n' > "$T/snapn"; printf '41\n42\n' > "$T/snaps"
printf 'git\npython\n' > "$T/pk"; : > "$T/fp"
printf 'root\n' > "$T/snapconf"
export MOCK_LOG=$LOG MOCK_PK=$T/pk MOCK_FP=$T/fp MOCK_SNAPN=$T/snapn MOCK_SNAPS=$T/snaps
run() { env PATH="$M:$PATH" HOME="$T/home" GRAPHITE_SNAPPER_CONFIG="$T/snapconf" GRAPHITE_STORE_PROTECTED="$PWD/graphite/system/usr/share/graphite/protected-packages" "$@"; }
jq_() { python3 -c "import json,sys; d=json.load(sys.stdin); sys.exit(0 if ($1) else 1)"; }
reset() { : > "$LOG"; printf 'git\npython\n' > "$T/pk"; : > "$T/fp"; printf '42\n' > "$T/snapn"; printf '41\n42\n' > "$T/snaps"; }

# ---- catalog / bundles / search
run "$B" catalog | jq_ 'd["ok"] and d["count"] == len(d["items"]) and d["count"] >= 70' && pass "catalog returns curated apps + bundles as JSON" || fail "catalog"
run "$B" catalog --category Featured | jq_ 'all(i["kind"] == "bundle" or i["featured"] for i in d["items"]) and any(i["kind"] == "bundle" for i in d["items"])' && pass "catalog --category Featured: featured apps + bundles" || fail "featured"
run "$B" catalog --category gaming | jq_ 'd["count"] == 11 and all(i["category"] == "Gaming" for i in d["items"])' && pass "catalog --category Gaming (case-insensitive)" || fail "category gaming"
run "$B" catalog --category Installed | jq_ 'sorted(i["id"] for i in d["items"]) == ["git", "python"]' && pass "catalog --category Installed reflects pacman -Qq (git, python)" || fail "installed category"
run "$B" catalog --category "Browsers & Comms" | jq_ 'd["count"] >= 10 and any(i["source"] == "flatpak" for i in d["items"])' && pass "catalog --category 'Browsers & Comms' mixes Arch + Flatpak" || fail "browsers"
run "$B" catalog --query blend | jq_ '[i["id"] for i in d["items"]] == ["bundle-creator", "blender"]' && pass "catalog --query filters" || fail "catalog query"
run "$B" catalog | jq_ 'all("installed" in i and "source_label" in i for i in d["items"]) and "flathub_enabled" in d' && pass "catalog annotates installed + source badge" || fail "annotation"
run "$B" catalog --category Nope >/dev/null; [[ $? == 2 ]] && pass "catalog rejects unknown category (exit 2)" || fail "unknown category"
run "$B" catalog --query 'x;id' >/dev/null; [[ $? == 2 ]] && pass "catalog rejects query with shell metacharacters" || fail "query injection"
run "$B" bundles | jq_ '[(b["name"], b["installed_count"], b["total_count"]) for b in d["bundles"]] == [("Gaming", 0, 10), ("Developer", 1, 8), ("Creator", 0, 6)]' && pass "bundles: installed_count / total_count (Developer 1/8: git)" || fail "bundles"
run "$B" search blender | jq_ 'd["ok"] and any(i["id"] == "blender" for i in d["curated"]) and any(i["package"] == "blender-doc" for i in d["repo"])' && pass "search: curated match + live pacman -Ss results" || fail "search"
run "$B" search blender | jq_ 'any("Flathub is not enabled" in n or "Flatpak is not installed" in n for n in d["notes"])' && pass "search degrades gracefully when Flathub is not enabled" || fail "search no flatpak"
run "$B" search b >/dev/null; [[ $? == 2 ]] && pass "search needs 2+ characters" || fail "short search"
run "$B" search -- '--help' >/dev/null 2>&1; rc=$?; [[ $rc == 2 ]] && pass "search rejects a query starting with -" || fail "dash query"
run "$B" search '$(id)' >/dev/null; [[ $? == 2 ]] && pass "search rejects \$( ) substitution" || fail "subst query"

# flatpak present + flathub
reset; echo com.spotify.Client > "$T/fp"
MOCK_FLATHUB=1 run "$B" search spotify | jq_ 'any(i["id"] == "spotify" and i["installed"] for i in d["curated"])' && pass "flatpak list --app marks Flatpak apps installed" || fail "flatpak installed"
MOCK_FLATHUB=1 run "$B" catalog --category Installed | jq_ 'any(i["id"] == "spotify" for i in d["items"])' && pass "Installed category includes Flatpak apps" || fail "installed flatpak"
: > "$T/fp"

# ---- dry runs
reset
run "$B" install blender --dry-run | jq_ 'd["dry_run"] and d["plan"]["snapshot_label"] == "graphite-store: install Blender" and d["plan"]["commands"] == ["pkexec snapper -c root create -c number -p -d graphite-store: install Blender", "pkexec pacman -S --needed --noconfirm -- blender"]' && pass "install --dry-run: snapshot label + exact pacman command" || fail "install dry-run"
run "$B" install bundle-gaming --dry-run | jq_ 'd["plan"]["kind"] == "bundle" and d["plan"]["snapshot_label"] == "graphite-store: install Gaming" and d["plan"]["commands"][-1] == "pkexec pacman -S --needed --noconfirm -- steam lutris mangohud lib32-mangohud gamemode lib32-gamemode wine winetricks gamescope discord"' && pass "bundle install --dry-run plans one snapshot + one pacman transaction" || fail "bundle dry-run"
run "$B" install bundle-developer --dry-run | jq_ '"git" not in [p["package"] for p in d["plan"]["packages"]] and any(p["package"] == "git" for p in d["plan"]["already"])' && pass "bundle install skips packages already installed" || fail "bundle skip installed"
run "$B" install spotify --dry-run | jq_ 'd["plan"]["commands"][-1] == "flatpak install --user -y --noninteractive flathub -- com.spotify.Client"' && pass "Flatpak install --dry-run plans flatpak install from flathub" || fail "flatpak dry-run"
run "$B" install flatpak:com.spotify.Client --dry-run | jq_ 'd["ok"]' && pass "flatpak:ID form accepted" || fail "flatpak: prefix"
run "$B" install pacman:htop --dry-run | jq_ 'd["plan"]["packages"][0]["package"] == "htop"' && pass "pacman:NAME form accepted (search results)" || fail "pacman: prefix"
run "$B" remove git --dry-run | jq_ 'd["plan"]["snapshot_label"] == "graphite-store: remove Git" and d["plan"]["commands"][-1] == "pkexec pacman -Rs --noconfirm -- git"' && pass "remove --dry-run: pre-remove snapshot + pacman -Rs" || fail "remove dry-run"
run "$B" plan install bundle-creator | jq_ 'd["plan"]["snapshot_label"] == "graphite-store: install Creator"' && pass "plan install (confirmation preview) returns the plan" || fail "plan"
run "$B" install blender --dry-run --no-snapshot | jq_ 'd["plan"]["snapshot_label"] is None and len(d["plan"]["commands"]) == 1' && pass "--no-snapshot drops the snapshot from the plan" || fail "no-snapshot plan"
[[ ! -s $LOG ]] || ! grep -qE 'snapper|pacman -(S|Rs)( |$)|flatpak (install|uninstall)' "$LOG" && pass "dry runs never call snapper, pacman -S/-Rs or flatpak install" || fail "dry-run side effects: $(cat "$LOG")"

# ---- strict validation
for bad in 'steam;id' '$(id)' '../../etc/passwd' '-rf' '--noconfirm' 'a b' 'foo|bar' 'x&y' 'a>b' '`id`' "a'b" '/etc/passwd' '..' '.hidden' '' 'a\nb'; do
  run "$B" install "$bad" --dry-run > "$T/o" 2>/dev/null; rc=$?
  if [[ $rc == 2 ]] && jq_ 'not d["ok"]' < "$T/o"; then pass "install rejects invalid id: $(printf %q "$bad")"; else fail "install accepted invalid id: $(printf %q "$bad") rc=$rc"; fi
done
run "$B" remove 'git;rm' --dry-run >/dev/null; [[ $? == 2 ]] && pass "remove rejects injection" || fail "remove injection"
run "$B" install blender --yes >/dev/null; [[ $? == 2 ]] && pass "unknown option rejected" || fail "unknown option"
run "$B" install >/dev/null; [[ $? == 2 ]] && pass "install without an id rejected" || fail "missing id"
run "$B" frobnicate >/dev/null; [[ $? == 2 ]] && pass "unknown command rejected" || fail "unknown command"
run "$B" remove python --dry-run >/dev/null; [[ $? == 2 ]] && pass "remove refuses protected system packages (python)" || fail "protected remove"
grep -q shell=True "$B" && fail "backend uses shell=True" || pass "backend never uses shell=True"
grep -qE 'os\.system|subprocess\.(call|Popen)\([^)]*shell *= *True' "$B" && fail "backend runs a shell" || pass "backend runs argument lists only"

# ---- mocked real runs
reset
run "$B" install blender > "$T/o"; rc=$?
[[ $rc == 0 ]] && jq_ 'd["ok"] and d["snapshot"]["status"] == "taken" and d["snapshot"]["number"] == 43' < "$T/o" && pass "install blender: snapshot #43 taken" || fail "install run: $(cat "$T/o")"
s=$(grep -n 'snapper -c root create' "$LOG" | head -1 | cut -d: -f1); p=$(grep -n 'pacman -S --needed' "$LOG" | head -1 | cut -d: -f1)
[[ -n $s && -n $p && $s -lt $p ]] && pass "snapshot is taken BEFORE pacman installs" || fail "ordering: $(cat "$LOG")"
grep -q 'pkexec snapper -c root create -c number -p -d graphite-store: install Blender' "$LOG" && pass "snapshot via pkexec with label 'graphite-store: install Blender'" || fail "snapshot label/pkexec"
grep -q 'pkexec pacman -S --needed --noconfirm -- blender' "$LOG" && pass "install via pkexec pacman -S --needed --noconfirm" || fail "pacman install cmd"
grep -qx blender "$T/pk" && pass "package recorded as installed" || fail "not installed"

reset
MOCK_SNAP_FAIL=1 run "$B" install blender > "$T/o"; rc=$?
[[ $rc == 1 ]] && jq_ 'not d["ok"] and d["snapshot"]["status"] == "failed" and "Nothing was installed" in d["error"]' < "$T/o" && pass "snapshot failure aborts the install" || fail "abort on snapshot failure"
! grep -q 'pacman -S' "$LOG" && pass "no pacman install after a failed snapshot" || fail "pacman ran after failed snapshot"
reset
MOCK_PKEXEC_DENY=1 run "$B" install bundle-gaming > "$T/o"; rc=$?
[[ $rc == 1 ]] && ! grep -q 'pacman -S' "$LOG" && pass "cancelled/denied pkexec snapshot aborts the bundle install" || fail "pkexec deny"
reset
MOCK_SNAP_FAIL=1 run "$B" install blender --no-snapshot > "$T/o"; rc=$?
[[ $rc == 0 ]] && grep -q 'pacman -S' "$LOG" && ! grep -q 'snapper -c root create' "$LOG" && pass "--no-snapshot installs without a snapshot" || fail "no-snapshot run"
reset
env PATH="$M:$PATH" HOME="$T/home" GRAPHITE_SNAPPER_CONFIG="$T/none" "$B" install blender > "$T/o"; rc=$?
[[ $rc == 0 ]] && jq_ 'd["snapshot"]["status"] == "unavailable" and "no Snapper root config" in d["message"]' < "$T/o" && pass "Snapper unavailable: installs and records it honestly" || fail "snapper unavailable: $(cat "$T/o")"
reset
MOCK_PACMAN_FAIL=1 run "$B" install blender > "$T/o"; rc=$?
[[ $rc == 1 ]] && jq_ 'not d["ok"] and "snapshot #43" in d["error"]' < "$T/o" && pass "pacman failure reported with the undo snapshot number" || fail "pacman failure"

reset
run "$B" install bundle-developer > "$T/o"; rc=$?
[[ $rc == 0 ]] && grep -q 'graphite-store: install Developer' "$LOG" && grep -q 'pacman -S --needed --noconfirm -- code docker docker-compose ripgrep fd lazygit tmux' "$LOG" && pass "Developer bundle installs the missing packages in one transaction after its snapshot" || fail "bundle run: $(cat "$LOG")"

reset
run "$B" remove git > "$T/o"; rc=$?
s=$(grep -n 'snapper -c root create' "$LOG" | head -1 | cut -d: -f1); p=$(grep -n 'pacman -Rs' "$LOG" | head -1 | cut -d: -f1)
[[ $rc == 0 && -n $s && -n $p && $s -lt $p ]] && grep -q 'graphite-store: remove Git' "$LOG" && pass "remove: pre-remove snapshot first, then pacman -Rs" || fail "remove run: $(cat "$LOG")"
reset
MOCK_SNAP_FAIL=1 run "$B" remove git > "$T/o"; rc=$?
[[ $rc == 1 ]] && ! grep -q 'pacman -Rs' "$LOG" && pass "remove aborts when the snapshot fails" || fail "remove abort"
reset
run "$B" remove blender > "$T/o"; rc=$?
[[ $rc == 0 ]] && jq_ 'd["changed"] == False' < "$T/o" && [[ ! -s $LOG || ! $(grep -c snapper "$LOG") -gt 0 ]] && pass "remove of a missing app changes nothing (no snapshot)" || fail "remove missing"

reset
MOCK_FLATHUB=1 run "$B" install spotify > "$T/o"; rc=$?
s=$(grep -n 'snapper -c root create' "$LOG" | head -1 | cut -d: -f1); p=$(grep -n 'flatpak install' "$LOG" | head -1 | cut -d: -f1)
[[ $rc == 0 && -n $s && -n $p && $s -lt $p ]] && grep -q 'flatpak install --user -y --noninteractive flathub -- com.spotify.Client' "$LOG" && pass "Flatpak install: snapshot first, then flatpak install flathub" || fail "flatpak install: $(cat "$LOG") $(cat "$T/o")"
reset
run "$B" install spotify > "$T/o"; rc=$?
[[ $rc == 1 ]] && jq_ '"Flathub is not enabled" in d["error"]' < "$T/o" && ! grep -q snapper "$LOG" && pass "Flatpak install without Flathub fails early (no snapshot)" || fail "flathub missing"
reset
echo com.spotify.Client > "$T/fp"
run "$B" remove spotify > "$T/o"; rc=$?
[[ $rc == 0 ]] && grep -q 'flatpak uninstall --user -y --noninteractive -- com.spotify.Client' "$LOG" && pass "Flatpak remove: flatpak uninstall" || fail "flatpak remove"
reset
run "$B" enable-flatpak --dry-run | jq_ 'd["dry_run"] and "flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo" in d["commands"]' && pass "enable-flatpak --dry-run plans installing flatpak + Flathub" || fail "enable-flatpak dry"
run "$B" status | jq_ 'd["ok"] and "snapshots_available" in d' && pass "status reports availability" || fail "status"

# ---- launcher + CLI
L=graphite/bin/graphite-store
[[ -x $L && -x $B ]] && pass "graphite-store and graphite-store-backend are executable" || fail "exec bits"
env PATH="$T/empty:/usr/bin:/bin" HOME="$T/home" "$L" open 2> "$T/o"; rc=$?
[[ $rc == 1 ]] && grep -q 'needs Quickshell' "$T/o" && pass "launcher falls back clearly when qs is missing" || fail "launcher fallback rc=$rc"
PATH="$PWD/graphite/bin:$PATH" graphite store bundles | jq_ 'len(d["bundles"]) == 3' && pass "graphite store bundles -> backend" || fail "graphite store"
graphite/bin/graphite help | grep -q '^  store ' && pass "graphite help lists store" || fail "help store"
"$L" bundles | jq_ 'd["ok"]' && pass "graphite-store bundles -> backend" || fail "launcher passthrough"

# ---- QML structure
Q=graphite/config/quickshell/graphite-store/shell.qml
python3 - "$Q" <<'PY' && pass "QML braces/brackets/parens balanced (strings + comments skipped)" || fail "QML unbalanced"
import sys
s = open(sys.argv[1], encoding="utf-8").read()
pairs = {")": "(", "]": "[", "}": "{"}
stack, i, n = [], 0, len(s)
while i < n:
    c = s[i]
    if s.startswith("//", i):
        i = s.find("\n", i); i = n if i < 0 else i; continue
    if s.startswith("/*", i):
        j = s.find("*/", i + 2); i = n if j < 0 else j + 2; continue
    if c in "\"'`":
        q = c; i += 1
        while i < n and s[i] != q:
            i += 2 if s[i] == "\\" else 1
        i += 1; continue
    if c in "([{": stack.append(c)
    elif c in ")]}":
        if not stack or stack.pop() != pairs[c]:
            sys.exit(1)
    i += 1
sys.exit(0 if not stack else 1)
PY
for imp in 'import Quickshell' 'import Quickshell.Io' 'import QtQuick' 'import QtQuick.Layouts'; do
  grep -qx "$imp" "$Q" && pass "QML has $imp" || fail "missing $imp"
done
grep -q 'title: "Graphite Store"' "$Q" && grep -q 'target: "store"' "$Q" && pass "window title Graphite Store + IPC target store" || fail "title/ipc"
[[ $(grep -c 'Colors.background.hslLightness > 0.5 ? "file:///usr/share/icons/hicolor/scalable/apps/graphiteos-light.svg"' "$Q") -ge 1 ]] \
  && grep -q 'graphiteos.svg"' "$Q" && pass "Design 3 light/dark logo switching (graphiteos-light.svg on light themes)" || fail "logo switching"
cmp <(grep -o 'Colors.background.hslLightness > 0.5 ? "file:///usr/share/icons/hicolor/scalable/apps/graphiteos-light.svg"' graphite/config/quickshell/graphite-bar/shell.qml | head -1) \
    <(grep -o 'Colors.background.hslLightness > 0.5 ? "file:///usr/share/icons/hicolor/scalable/apps/graphiteos-light.svg"' "$Q" | head -1) && pass "logo switch identical to the bar" || fail "logo differs from bar"
miss=""; for tok in background surface overlay foreground muted accent accentText red; do grep -q "Colors.$tok\b" "$Q" || miss="$miss $tok"; done
[[ -z $miss ]] && pass "QML uses the theme tokens (colors.json / Colors.qml)" || fail "missing theme tokens:$miss"
! grep -qE '"#[0-9a-fA-F]{6}"' <(grep -v '#99000000' "$Q") && pass "no hard-coded palette colours (only the dialog scrim)" || fail "hard-coded colours"
for c in Featured Bundles "Browsers & Comms" Development Gaming Creative Utilities Installed; do
  grep -q "\[\"$c\", " "$Q" && pass "sidebar category: $c" || fail "sidebar $c missing"
done
grep -q 'searchField' "$Q" && grep -q '"graphite-store-backend", "search"' "$Q" && pass "live search bar wired to backend search" || fail "search bar"
grep -q 'label: card.modelData.source_label' "$Q" && grep -q '"Flatpak" : "Arch"' "$Q" && pass "app cards show the Arch / Flatpak source badge" || fail "source badge"
grep -q 'root.askChange("install", card.modelData)' "$Q" && grep -q 'root.askChange("remove", card.modelData)' "$Q" && pass "app cards have Install / Remove" || fail "install/remove buttons"
grep -q 'installed_count + " / " + bc.modelData.total_count + " installed"' "$Q" && pass "bundle cards show the installed pill + progress" || fail "bundle pill"
grep -q 'confirmOpen' "$Q" && grep -q '"graphite-store-backend", "plan"' "$Q" && grep -q 'A Btrfs snapshot' "$Q" && pass "confirmation preview dialog with the pre-install Btrfs snapshot notice" || fail "confirm dialog"
grep -q '"graphite-store-backend", root.confirmAction' "$Q" && pass "confirmed action runs through the backend" || fail "confirm action"
! grep -qE '(^|[^a-z-])(pacman|snapper|flatpak)"?,? *"?-' "$Q" && pass "QML never calls pacman/snapper/flatpak directly" || fail "QML calls tools directly"
! grep -rqE 'pkill -x qs|pgrep -x qs' graphite/config/quickshell/graphite-store graphite/bin/graphite-store && pass "no forbidden pkill/pgrep -x qs" || fail "forbidden qs kill"

# ---- desktop entry + packaging
D=graphite/assets/store/graphite-store.desktop
grep -qx 'Name=Graphite Store' "$D" && grep -qx 'Categories=System;PackageManager;' "$D" && grep -qx 'Exec=graphite-store' "$D" && pass ".desktop: Name=Graphite Store, Categories=System;PackageManager;" || fail ".desktop fields"
if command -v desktop-file-validate >/dev/null; then desktop-file-validate "$D" >/dev/null 2>&1 && pass "desktop-file-validate passes" || fail "desktop-file-validate"; else echo "skip desktop-file-validate"; fi
P=graphite/pkgs/graphite-config/PKGBUILD
pr=$(sed -n "s/^pkgrel=//p" "$P"); [[ $pr =~ ^[0-9]+$ ]] && (( pr >= 41 )) && pass "graphite-config pkgrel >= 41 ($pr)" || fail "pkgrel"
grep -q 'assets/store/catalog.json' "$P" && grep -q 'usr/share/applications/graphite-store.desktop' "$P" && pass "PKGBUILD installs catalog + .desktop" || fail "PKGBUILD store files"
[[ -f graphite/config/quickshell/graphite-store/shell.qml ]] && pass "store QML under config/quickshell (copied to /etc/skel by the PKGBUILD)" || fail "qml location"
[[ -f graphite/migrations/1798012800.sh ]] && bash -n graphite/migrations/1798012800.sh && pass "migration adds the store window for existing users" || fail "migration"
grep -q 'graphite-store/Colors.qml' graphite/bin/graphite-theme && pass "graphite-theme writes the store palette" || fail "theme palette"
[[ -f docs/store.md ]] && grep -q 'graphite-store-backend' docs/store.md && grep -qi 'snapshot' docs/store.md && pass "docs/store.md documents the store" || fail "docs"
python3 -c 'import ast,sys; ast.parse(open(sys.argv[1]).read())' "$B" && pass "backend parses as Python" || fail "backend syntax"

echo "store-check ok=$ok fails=$fails"; exit $((fails>0))
