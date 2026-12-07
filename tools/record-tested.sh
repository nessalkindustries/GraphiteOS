#!/usr/bin/env bash
# Record a PASSING test run in docs/last-tested.md (date, commit, profile, Arch input).
# Run it by hand after a run passed; it never runs a test and never publishes anything.
#   tools/record-tested.sh PROFILE [--checks LIST] [--iso NAME] [--snapshot YYYY/MM/DD] [--note TEXT]
#   PROFILE: desktop | quick | packages   (the tests/qemu-install.py profiles, docs/updates.md)
# The date is the day of the run. Installed systems follow live Arch mirrors, so the record says
# which Arch the run saw: the ISO's archive day for the install, live Arch for `graphite update`.
set -euo pipefail
cd "$(dirname "$0")/.."
die() { echo "record-tested: $*" >&2; exit 1; }
PROFILE=${1:-}; shift || true
case $PROFILE in desktop|quick|packages) ;; *) die "usage: $0 desktop|quick|packages [--checks LIST] [--iso NAME] [--snapshot YYYY/MM/DD] [--note TEXT]" ;; esac
CHECKS=-; ISO=-; NOTE=-; SNAP=
while (($#)); do
  case $1 in
    --checks) CHECKS=${2:?--checks needs a value}; shift ;;
    --iso) ISO=${2:?--iso needs a value}; shift ;;
    --snapshot) SNAP=${2:?--snapshot needs YYYY/MM/DD}; shift ;;
    --note) NOTE=${2:?--note needs a value}; shift ;;
    *) die "unknown option $1" ;;
  esac
  shift
done
# a record of a dirty tree would name a commit that was not what ran
[[ -z $(git status --porcelain --untracked-files=no -- . ':!docs/last-tested.md') ]] || die "tracked files have uncommitted changes; commit first so the commit hash is what was tested"
COMMIT=$(git rev-parse --short HEAD)
[[ -n ${SNAP:-} ]] || SNAP=$(grep -m1 '^GRAPHITE_SNAPSHOT=' build.sh | grep -oE '[0-9]{4}/[0-9]{2}/[0-9]{2}' || true)
UPD=no; [[ $PROFILE == desktop || ,$CHECKS, == *,update,* ]] && UPD=yes
# the table cells must not break on a pipe
clean() { printf '%s' "${1//|//}"; }
row="| $(date +%F) | $COMMIT | $PROFILE | $(clean "$CHECKS") | $(clean "$ISO") | ${SNAP:-?} | $UPD | $(clean "$NOTE") |"
F=docs/last-tested.md
if [[ ! -f $F ]]; then
  cat > "$F" <<'HDR'
# Last tested

Passing runs only, newest last. See docs/updates.md for what each profile covers and what it does not.
"Live Arch" = `graphite update` / `pacman -Syu` ran against the live Arch mirrors that day; the ISO
install itself uses the archive day shown.

| Date | Commit | Profile | Checks | ISO | ISO archive day | Live Arch update tested | Note |
|---|---|---|---|---|---|---|---|
HDR
fi
echo "$row" >> "$F"
echo "recorded: $row"
