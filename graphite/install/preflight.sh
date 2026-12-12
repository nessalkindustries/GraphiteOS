# shellcheck shell=bash
# Sanity checks; make sure [multilib] and the [graphite] overlay are configured.
PACMAN_CONF=${GRAPHITE_PACMAN_CONF:-/etc/pacman.conf}   # overrides for tests only
[[ -f ${GRAPHITE_ARCH_RELEASE:-/etc/arch-release} ]] || { echo "error: Graphite installs on Arch Linux only" >&2; exit 1; }
if [[ ! -d $TARGET_HOME ]]; then
  # Live ISO: /home/graphite is not baked into the image; create it here.
  install -d -m750 -o "$TARGET_USER" -g "$(id -gn "$TARGET_USER")" "$TARGET_HOME"
fi
if ((PACKAGES)); then
  if ! grep -q '^\[multilib\]' "$PACMAN_CONF"; then
    log "enabling [multilib] (Steam / 32-bit Vulkan)"
    printf '\n[multilib]\nInclude = /etc/pacman.d/mirrorlist\n' >> "$PACMAN_CONF"
  fi
  if ! grep -q '^\[graphite\]' "$PACMAN_CONF"; then
    if [[ -z $REPO ]]; then
      for d in /var/lib/graphite/repo /opt/graphite-repo; do [[ -f $d/graphite.db ]] && { REPO=$d; break; }; done
    fi
    [[ -n $REPO && -f $REPO/graphite.db ]] || { echo "error: no [graphite] repo configured; pass --repo DIR" >&2; exit 1; }
    siglevel=$(graphite_repo_siglevel "$REPO") || exit 1
    if [[ $siglevel == Required ]]; then
      # signed repo: trust exactly its key (locally signed), like graphite-iso-install
      pacman-key --add "$REPO/graphite.pub" >/dev/null
      pacman-key --lsign-key "$(cat "$REPO/graphite.fpr")" >/dev/null
    fi
    log "adding [graphite] overlay repo ($REPO, SigLevel = $siglevel), listed after the official repos"
    { [[ $siglevel == Required ]] || printf '\n# DEV BUILD: [graphite] is an UNSIGNED developer repo; packages from it are not verified (docs/package-repo.md)'
      printf '\n[graphite]\nSigLevel = %s\nServer = file://%s\n' "$siglevel" "$REPO"; } >> "$PACMAN_CONF"
  fi
fi
