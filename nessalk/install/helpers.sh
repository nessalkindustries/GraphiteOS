# shellcheck shell=bash
# Shared helpers for install phases (sourced, not executed).
log()  { printf '\e[38;2;94;234;212m==>\e[0m %s\n' "$*"; }
warn() { printf '\e[33mwarning:\e[0m %s\n' "$*" >&2; }
# Signature policy for a local [nessalk] repo directory (also inline in nessalk-iso-install).
# Signed (nessalk.pub + nessalk.fpr): "Required". Unsigned: only as an explicit developer
# exception, the marker nessalk.unsigned (tools/build-repo.sh writes it for TEST BUILDS) or
# NESSALK_ALLOW_UNSIGNED_REPO=1; then "Optional TrustAll" with a warning. Otherwise refuse (rc 1).
nessalk_repo_siglevel() {
  local d=$1
  if [[ -f $d/nessalk.pub && -s $d/nessalk.fpr ]]; then echo Required; return 0; fi
  if [[ -f $d/nessalk.unsigned || ${NESSALK_ALLOW_UNSIGNED_REPO:-0} == 1 ]]; then
    echo "WARNING: the [nessalk] repo at $d is UNSIGNED (developer test build): its packages are NOT verified" >&2
    echo "Optional TrustAll"; return 0
  fi
  echo "error: the [nessalk] repo at $d has no signing key (nessalk.pub + nessalk.fpr) and is not marked as an unsigned test build (nessalk.unsigned); refusing to install unverified packages. For a developer build you made yourself: NESSALK_ALLOW_UNSIGNED_REPO=1 (docs/package-repo.md)" >&2
  return 1
}
# Print package names from list files, skipping comments and blank lines.
pkg_list() { sed -e 's/#.*//' -e '/^[[:space:]]*$/d' "$@"; }
# Run a command as the target user. setpriv (util-linux) instead of runuser/su:
# no PAM session, so it also works in early boot (nessalk-home.service) and chroots.
as_user() {
  setpriv --reuid="$TARGET_USER" --regid="$(id -g "$TARGET_USER")" --init-groups \
    env HOME="$TARGET_HOME" USER="$TARGET_USER" LOGNAME="$TARGET_USER" "$@"
}
