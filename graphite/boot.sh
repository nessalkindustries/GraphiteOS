#!/usr/bin/env bash
# Online bootstrap for an existing Arch install:
#   curl -fsSL https://raw.githubusercontent.com/nessalkindustries/GraphiteOS/main/graphite/boot.sh | bash
# Or install from the ISO (graphite-iso-install) or a local checkout:
#   sudo ./graphite/install.sh --user "$USER"
set -euo pipefail
GRAPHITE_REPO=${GRAPHITE_REPO:-https://github.com/nessalkindustries/GraphiteOS.git}
GRAPHITE_REF=${GRAPHITE_REF:-main}
sudo pacman -Syu --noconfirm --needed git
sudo rm -rf /opt/graphite
sudo git clone --branch "$GRAPHITE_REF" "$GRAPHITE_REPO" /opt/graphite
exec sudo /opt/graphite/install.sh --user "$USER"
