# Welcome wizard and everyday hardware polish

## Welcome wizard (`graphite-welcome`)

Open it with `graphite welcome`, `graphite-welcome`, or **Welcome to Graphite** in the app launcher.
It is a Quickshell window (`~/.config/quickshell/graphite-welcome/shell.qml`) with five steps:

1. **Welcome**: short intro and key shortcuts, with a **Don't show on next login** checkbox.
2. **Network & Display**: connection status and a summary of the displays, plus a shortcut to
   Settings > Displays for scale and refresh rate.
3. **Theme & Look**: live theme preset switcher.
4. **Hardware & Safety Check**: graphics/Wayland, power profile, Snapper snapshots, printers,
   fingerprint reader and Secure Boot, shown as status pills.
5. **Apps & Backups**: buttons for Graphite Store (bundles), Graphite Settings and Backups, then Finish.

The window reads everything through `graphite-welcome-backend`, which prints JSON and validates
every argument (exit status 2 for invalid input). It runs commands as argument lists, never through a shell.

```
graphite-welcome-backend status --json
graphite-welcome-backend themes
graphite-welcome-backend set-theme graphite-nord
graphite-welcome-backend open-app store|settings|backups|displays|hardware
graphite-welcome-backend complete [--dont-show-again]
graphite-welcome-backend reset
```

### When it opens at login

Hyprland starts `graphite-welcome --autostart` at login (and `/etc/xdg/autostart/graphite-welcome.desktop`
does the same for desktops that read XDG autostart entries). `--autostart` exits quietly when:

- `~/.config/graphite/welcome-done` exists (Finish, or the checkbox, writes it),
- the session is the live ISO,
- the older guided setup (`graphite-firstboot`) has not finished yet, so two setup windows never stack.

`graphite welcome reset` makes it open again at the next login. Existing users get the wizard files
through migration `1798200000`, which marks the wizard done for them (they can open it with `graphite welcome`).

`graphite welcome` used to be an alias of `graphite firstboot`; the guided setup is still `graphite firstboot`.

Backups: Graphite does not ship a separate backups app yet, so the **Backups** button opens Graphite Settings
(and `graphite-backups` instead once that command exists).

## Hardware (`graphite hardware`)

```
graphite hardware status [--json]
graphite hardware printers status | enable [--dry-run] | discover
graphite hardware fingerprint status | enroll | verify | list
graphite hardware secureboot status | setup-plan
graphite hardware monitors status | apply-dock [--dry-run]
```

- **Printers**: checks CUPS, Avahi (mDNS) and `mdns_minimal` in `/etc/nsswitch.conf`.
  `enable` runs `pkexec systemctl enable --now cups.socket` and `... avahi-daemon.service`
  (asks for your password). It never edits `nsswitch.conf`; if mDNS is missing there it prints the line to add.
  `discover` lists network printers from `avahi-browse` and devices from `lpinfo -v`.
- **Fingerprint**: detects the reader with `fprintd-list` and `lsusb`, lists enrolled fingers, and runs
  the interactive `fprintd-enroll` / `fprintd-verify` in a terminal. It reports which PAM files use
  `pam_fprintd` and never edits `/etc/pam.d/`.
- **Secure Boot**: reads the EFI `SecureBoot` and `SetupMode` variables and `sbctl status`.
  `setup-plan` only prints the safe steps (Graphite's `graphite secureboot setup --microsoft` signs
  GRUB and the kernels, verifies, and enrolls keys last) with warnings. Keys are never created or
  enrolled automatically. See `docs/secure-boot.md`.
- **Monitors / dock**: `apply-dock` reads `hyprctl monitors all -j` and the lid state
  (`/proc/acpi/button/lid/*/state`).
  - Lid closed **and** an external monitor connected: the internal panel (eDP/LVDS/DSI) is turned off.
  - Otherwise (lid open, no lid, or lid closed with no external monitor): a panel that this tool turned
    off is turned back on. A panel you turned off yourself in Settings is left alone.

  So unplugging the dock always brings the laptop screen back, even with the lid closed.

`graphite-monitor-hotplug` starts once per session, applies the dock layout, and listens to Hyprland's
event socket for `monitoradded` / `monitorremoved`. After 1.5 s of quiet it runs `apply-dock` again.

Packages added to the base install (`graphite/packages/base.txt`): `cups`, `nss-mdns`, `avahi`,
`fprintd`, `sbctl`. Services are not enabled automatically.

## Testing

`bash tests/welcome-hardware-check.sh` runs the backend, launcher, QML structure, hardware commands and
the hotplug helper against mocked tools and fake lid/EFI state. The wizard has not yet been rendered in a
live Quickshell session, and the hardware commands have not been tried on physical printers,
fingerprint readers, Secure Boot firmware or docks.
