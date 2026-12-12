#!/bin/bash
# shellcheck disable=SC2034  # S, W, G are used inside check() strings (eval)
# Static live-ISO security check (no VM). Pins the live-session lockdown: no network login
# with empty/root passwords, SSH and docker not started automatically, sudo rule scoped to
# the wheel group, installed-system sudo still asks for a password.
set -u
R=$(cd "$(dirname "$0")/.." && pwd); A=$R/airootfs/etc; ok=0; fails=0
pass() { echo "ok   $1"; ok=$((ok+1)); }
fail() { echo "FAIL $1"; fails=$((fails+1)); }
check() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }
active() { grep -vE '^[[:space:]]*(#|$)' "$1" 2>/dev/null; }

S=$A/ssh/sshd_config.d/10-archiso.conf
check "sshd drop-in forbids empty passwords" 'active "$S" | grep -qxE "PermitEmptyPasswords[[:space:]]+no"'
check "sshd drop-in forbids root password login" 'active "$S" | grep -qxE "PermitRootLogin[[:space:]]+(no|prohibit-password|without-password)"'
check "sshd drop-in does not allow empty passwords or root password login" '! active "$S" | grep -qiE "^(PermitEmptyPasswords[[:space:]]+yes|PermitRootLogin[[:space:]]+yes)"'

W=$A/systemd/system
for u in sshd docker; do
  check "$u.service is not enabled on the live ISO (any target)" '[ -z "$(find "$W"/*.wants -maxdepth 1 \( -name "$u.service" -o -name "$u.socket" \) 2>/dev/null)" ]'
done

check "live user is not in the docker group (group)" '! grep -E "^docker:" "$A/group" | cut -d: -f4 | tr "," "\n" | grep -qx graphite'
check "live user is not in the docker group (gshadow)" '! grep -E "^docker:" "$A/gshadow" | cut -d: -f4 | tr "," "\n" | grep -qx graphite'

G=$A/sudoers.d/g-wheel
check "live sudoers rule is limited to the wheel group" '[ "$(active "$G" | wc -l)" = 1 ] && active "$G" | grep -qE "^%wheel[[:space:]]"'
check "live sudoers file is mode 0440 in profiledef.sh" 'grep -qF "[\"/etc/sudoers.d/g-wheel\"]=\"0:0:440\"" "$R/profiledef.sh"'
check "live user is in wheel (graphite-installer uses sudo -n)" 'grep -E "^wheel:" "$A/group" | cut -d: -f4 | tr "," "\n" | grep -qx graphite'
check "installed-system sudoers asks for a password" '! active "$R/graphite/system/etc/sudoers.d/10-graphite-wheel" | grep -q NOPASSWD'

# graphite-autorun stays dormant unless graphite.autorun= is on the kernel command line
check "graphite-autorun only runs with graphite.autorun= on the kernel command line" 'grep -q "^ConditionKernelCommandLine=graphite.autorun" "$W/graphite-autorun.service"'

# --- tty1 autologin and the archiso script= hook ---------------------------------------------
GT=$W/getty@tty1.service.d/autologin.conf
check "tty1 autologin is not root" '! grep -qE -- "--autologin[[:space:]]+root" "$GT"'
check "tty1 autologin is the unprivileged live user" 'grep -qE -- "--autologin[[:space:]]+graphite([[:space:]]|$)" "$GT"'
check "archiso script= hook (.automated_script.sh) is gone from the live image" '[ ! -e "$R/airootfs/root/.automated_script.sh" ] && ! grep -q "automated_script" "$R/profiledef.sh" "$R/airootfs/root/.zlogin"'

# --- graphite-autorun: behavioural check of the real ExecStart line (box-only, localhost) ----
U=$W/graphite-autorun.service
check "graphite-autorun limits curl to http/https (also for redirects)" 'grep -q -- "--proto =http,https" "$U" && grep -q -- "--proto-redir =http,https" "$U"'
if command -v curl >/dev/null && command -v python3 >/dev/null; then
  X=$(mktemp -d); trap 'rm -rf "$X"' EXIT
  cmd=$(sed -n "s/^ExecStart=\/usr\/bin\/bash -c '\(.*\)'\$/\1/p" "$U"); cmd=${cmd//\\\\/\\}
  cmd=${cmd//\/proc\/cmdline/$X\/cmdline}; cmd=${cmd//\/tmp\/autorun.sh/$X\/autorun.sh}
  mkdir "$X/www"; printf '#!/bin/sh\ntouch "%s/ran"\n' "$X" > "$X/www/ok.sh"
  cat > "$X/srv.py" <<'PY'
import http.server, sys
class H(http.server.SimpleHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/redir.sh":
            self.send_response(302); self.send_header("Location", "file:///etc/hostname"); self.end_headers()
        else: super().do_GET()
    def log_message(self, *a): pass
http.server.ThreadingHTTPServer(("127.0.0.1", 0), H).serve_forever()
PY
  ( cd "$X/www" && exec python3 "$X/srv.py" > "$X/port.txt" 2>&1 ) & SRV=$!
  # the server picks a free port; read it back from the listening socket
  port=""; for _ in $(seq 1 50); do port=$(ss -ltnp 2>/dev/null | awk -v p="pid=$SRV," '$0 ~ p {n=split($4,a,":"); print a[n]; exit}'); [ -n "$port" ] && break; sleep 0.1; done
  runcmd() { echo "root=x graphite.autorun=$1 quiet" > "$X/cmdline"; rm -f "$X/ran" "$X/autorun.sh"; timeout 30 bash -c "$cmd" >/dev/null 2>&1; }
  if [ -n "$port" ]; then
    runcmd "http://127.0.0.1:$port/ok.sh"; check "graphite-autorun still fetches and runs an http script (harness path)" '[ -e "$X/ran" ]'
    runcmd "file:///etc/hostname";         check "graphite-autorun refuses a file:// URL" '[ ! -e "$X/ran" ] && [ ! -s "$X/autorun.sh" ]'
    runcmd "ftp://127.0.0.1/ok.sh";        check "graphite-autorun refuses an ftp:// URL" '[ ! -e "$X/ran" ]'
    runcmd "http://127.0.0.1:$port/redir.sh"; check "graphite-autorun refuses an http redirect to file://" '[ ! -e "$X/ran" ] && [ ! -s "$X/autorun.sh" ]'
  else fail "graphite-autorun behaviour check: could not start the local test server"; fi
  kill "$SRV" 2>/dev/null
else echo "skip graphite-autorun behaviour checks (curl/python3 missing)"; fi

echo "live-iso-check ok=$ok fails=$fails"; exit $((fails>0))
