# shellcheck shell=bash
# Install Nessalk through pacman: config package + meta-packages from [nessalk].
if ((PACKAGES)); then
  # pipewire-jack named explicitly: otherwise pacman resolves the "jack" dependency
  # of some desktop packages to jack2, which conflicts with pipewire-jack.
  # nessalk-agent: local assistant (Super+Shift+A) + llama-cpp; nessalk-agent-model and
  # nessalk-agent-voice-model: its offline models (~1.4 GB + ~60 MB; nessalk-iso-install has
  # already put them in from the ISO)
  pkgs=(pipewire-jack nessalk-config nessalk-desktop nessalk-agent nessalk-agent-model nessalk-agent-voice-model)
  [[ $PROFILE == full ]] && pkgs+=(nessalk-gaming nessalk-dev)
  ((NVIDIA)) && pkgs+=(nessalk-nvidia)
  # nessalk-nvidia brings nvidia-open (kernel 'linux'); the installer also installs linux-lts, which needs its own prebuilt modules
  ((NVIDIA)) && pacman -Qq linux-lts >/dev/null 2>&1 && pkgs+=(nvidia-open-lts)
  pacman -Syu --needed --noconfirm "${pkgs[@]}"
else
  log "skipping packages"
fi
