#!/usr/bin/env bash
# Online bootstrap for an existing Arch install:
#   curl -fsSL https://raw.githubusercontent.com/nessalkindustries/NessalkOS/main/nessalk/boot.sh | bash
# Or install from the ISO (nessalk-iso-install) or a local checkout:
#   sudo ./nessalk/install.sh --user "$USER"
set -euo pipefail
NESSALK_REPO=${NESSALK_REPO:-https://github.com/nessalkindustries/NessalkOS.git}
NESSALK_REF=${NESSALK_REF:-main}
sudo pacman -Syu --noconfirm --needed git
sudo rm -rf /opt/nessalk
sudo git clone --branch "$NESSALK_REF" "$NESSALK_REPO" /opt/nessalk
exec sudo /opt/nessalk/install.sh --user "$USER"
