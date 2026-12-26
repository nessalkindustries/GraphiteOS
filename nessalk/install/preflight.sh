# shellcheck shell=bash
# Sanity checks; make sure [multilib] and the [nessalk] overlay are configured.
PACMAN_CONF=${NESSALK_PACMAN_CONF:-/etc/pacman.conf}   # overrides for tests only
[[ -f ${NESSALK_ARCH_RELEASE:-/etc/arch-release} ]] || { echo "error: Nessalk installs on Arch Linux only" >&2; exit 1; }
if [[ ! -d $TARGET_HOME ]]; then
  # Live ISO: /home/nessalk is not baked into the image; create it here.
  install -d -m750 -o "$TARGET_USER" -g "$(id -gn "$TARGET_USER")" "$TARGET_HOME"
fi
if ((PACKAGES)); then
  if ! grep -q '^\[multilib\]' "$PACMAN_CONF"; then
    log "enabling [multilib] (Steam / 32-bit Vulkan)"
    printf '\n[multilib]\nInclude = /etc/pacman.d/mirrorlist\n' >> "$PACMAN_CONF"
  fi
  if ! grep -q '^\[nessalk\]' "$PACMAN_CONF"; then
    if [[ -z $REPO ]]; then
      for d in /var/lib/nessalk/repo /opt/nessalk-repo; do [[ -f $d/nessalk.db ]] && { REPO=$d; break; }; done
    fi
    [[ -n $REPO && -f $REPO/nessalk.db ]] || { echo "error: no [nessalk] repo configured; pass --repo DIR" >&2; exit 1; }
    siglevel=$(nessalk_repo_siglevel "$REPO") || exit 1
    if [[ $siglevel == Required ]]; then
      # signed repo: trust exactly its key (locally signed), like nessalk-iso-install
      pacman-key --add "$REPO/nessalk.pub" >/dev/null
      pacman-key --lsign-key "$(cat "$REPO/nessalk.fpr")" >/dev/null
    fi
    log "adding [nessalk] overlay repo ($REPO, SigLevel = $siglevel), listed after the official repos"
    { [[ $siglevel == Required ]] || printf '\n# DEV BUILD: [nessalk] is an UNSIGNED developer repo; packages from it are not verified (docs/package-repo.md)'
      printf '\n[nessalk]\nSigLevel = %s\nServer = file://%s\n' "$siglevel" "$REPO"; } >> "$PACMAN_CONF"
  fi
fi
