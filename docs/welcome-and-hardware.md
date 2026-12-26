# Welcome wizard and everyday hardware polish

## Welcome wizard (`nessalk-welcome`)

Open it with `nessalk welcome`, `nessalk-welcome`, or **Welcome to Nessalk** in the app launcher.
It is a Quickshell window (`~/.config/quickshell/nessalk-welcome/shell.qml`) with five steps:

1. **Welcome**: short intro and key shortcuts, with a **Don't show on next login** checkbox.
2. **Network & Display**: connection status and a summary of the displays, plus a shortcut to
   Settings > Displays for scale and refresh rate.
3. **Theme & Look**: live theme preset switcher.
4. **Hardware & Safety Check**: graphics/Wayland, power profile, Snapper snapshots, printers,
   fingerprint reader and Secure Boot, shown as status pills.
5. **Apps & Backups**: buttons for Nessalk Store (bundles), Nessalk Settings and Backups, then Finish.

The window reads everything through `nessalk-welcome-backend`, which prints JSON and validates
every argument (exit status 2 for invalid input). It runs commands as argument lists, never through a shell.

```
nessalk-welcome-backend status --json
nessalk-welcome-backend themes
nessalk-welcome-backend set-theme nessalk-nord
nessalk-welcome-backend open-app store|settings|backups|displays|hardware
nessalk-welcome-backend complete [--dont-show-again]
nessalk-welcome-backend reset
```

### When it opens at login

Hyprland starts `nessalk-welcome --autostart` at login (and `/etc/xdg/autostart/nessalk-welcome.desktop`
does the same for desktops that read XDG autostart entries). `--autostart` exits quietly when:

- `~/.config/nessalk/welcome-done` exists (Finish, or the checkbox, writes it),
- the session is the live ISO,
- the older guided setup (`nessalk-firstboot`) has not finished yet, so two setup windows never stack.

`nessalk welcome reset` makes it open again at the next login. Existing users get the wizard files
through migration `1798200000`, which marks the wizard done for them (they can open it with `nessalk welcome`).

`nessalk welcome` used to be an alias of `nessalk firstboot`; the guided setup is still `nessalk firstboot`.

Backups: Nessalk does not ship a separate backups app yet, so the **Backups** button opens Nessalk Settings
(and `nessalk-backups` instead once that command exists).

## Hardware (`nessalk hardware`)

```
nessalk hardware status [--json]
nessalk hardware printers status | enable [--dry-run] | discover
nessalk hardware fingerprint status | enroll | verify | list
nessalk hardware secureboot status | setup-plan
nessalk hardware monitors status | apply-dock [--dry-run]
```

- **Printers**: checks CUPS, Avahi (mDNS) and `mdns_minimal` in `/etc/nsswitch.conf`.
  `enable` runs `pkexec systemctl enable --now cups.socket` and `... avahi-daemon.service`
  (asks for your password). It never edits `nsswitch.conf`; if mDNS is missing there it prints the line to add.
  `discover` lists network printers from `avahi-browse` and devices from `lpinfo -v`.
- **Fingerprint**: detects the reader with `fprintd-list` and `lsusb`, lists enrolled fingers, and runs
  the interactive `fprintd-enroll` / `fprintd-verify` in a terminal. It reports which PAM files use
  `pam_fprintd` and never edits `/etc/pam.d/`.
- **Secure Boot**: reads the EFI `SecureBoot` and `SetupMode` variables and `sbctl status`.
  `setup-plan` only prints the safe steps (Nessalk's `nessalk secureboot setup --microsoft` signs
  GRUB and the kernels, verifies, and enrolls keys last) with warnings. Keys are never created or
  enrolled automatically. See `docs/secure-boot.md`.
- **Monitors / dock**: `apply-dock` reads `hyprctl monitors all -j` and the lid state
  (`/proc/acpi/button/lid/*/state`).
  - Lid closed **and** an external monitor connected: the internal panel (eDP/LVDS/DSI) is turned off.
  - Otherwise (lid open, no lid, or lid closed with no external monitor): a panel that this tool turned
    off is turned back on. A panel you turned off yourself in Settings is left alone.

  So unplugging the dock always brings the laptop screen back, even with the lid closed.

`nessalk-monitor-hotplug` starts once per session, applies the dock layout, and listens to Hyprland's
event socket for `monitoradded` / `monitorremoved`. After 1.5 s of quiet it runs `apply-dock` again.

Packages added to the base install (`nessalk/packages/base.txt`): `cups`, `nss-mdns`, `avahi`,
`fprintd`, `sbctl`. Services are not enabled automatically.

## Testing

`bash tests/welcome-hardware-check.sh` runs the backend, launcher, QML structure, hardware commands and
the hotplug helper against mocked tools and fake lid/EFI state. The wizard has not yet been rendered in a
live Quickshell session, and the hardware commands have not been tried on physical printers,
fingerprint readers, Secure Boot firmware or docks.
