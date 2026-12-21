# Graphite Settings

Open **Graphite Settings** with `Super+I`, from the launcher, or with `graphite-settings`.
It is a Quickshell app (`~/.config/quickshell/graphite-settings/shell.qml`). If Quickshell is not
installed, `graphite-settings` says so and you can use the command line instead.

## Pages

| Page | What it does |
| --- | --- |
| Appearance | Theme, bar (Quickshell/Waybar), theme from wallpaper, text size, high contrast |
| Displays | Per-display resolution/refresh rate, position, scale, enable/disable; global scale |
| Input | Keyboard layout, pointer speed, natural scrolling |
| Wi-Fi | Radio on/off, scan, connect (password prompt), disconnect, forget saved networks |
| Bluetooth | Adapter on/off, scan, pair, connect, disconnect, remove |
| Audio | Output and input devices, default device, volume 0–100 %, mute (PipeWire) |
| Power | Power profile (performance / balanced / power saver), battery, machine type, GPU, lid, sleep |
| Updates & Snapshots | Boot status of the last update, check for updates, update now, Snapper snapshots with one-click rollback |
| Theme store, Apps | Signed theme packages, app search/install |
| About | System, kernel, CPU, memory, graphics |

If hardware or a service is missing (no Wi-Fi adapter, no Bluetooth adapter, no battery on a
desktop, PipeWire not running), the page shows a clear message instead of failing.
Rolling back, forgetting a network, removing a Bluetooth device and disabling a display always
ask for confirmation first.

## Command line

Appearance, global display scale and input settings:

```
graphite settings get
graphite settings set kb_layout de
```

The system pages use `graphite-settings-backend`, which prints one JSON object per call and
validates every argument (unknown values, shell metacharacters and out-of-range numbers are
rejected with exit status 2):

```
graphite-settings-backend displays
graphite-settings-backend display-set DP-2 2560x1440@59.95 1920x0 1.5
graphite-settings-backend display-reset [OUTPUT]
graphite-settings-backend wifi [--rescan]
graphite-settings-backend wifi-connect SSID        # password read from stdin
graphite-settings-backend wifi-forget SSID --yes
graphite-settings-backend bluetooth
graphite-settings-backend bluetooth-scan 8
graphite-settings-backend bluetooth-pair AA:BB:CC:DD:EE:FF
graphite-settings-backend audio
graphite-settings-backend audio-volume sink 40 55
graphite-settings-backend power
graphite-settings-backend power-profile balanced
graphite-settings-backend updates
graphite-settings-backend update-check
graphite-settings-backend rollback 3 --yes        # asks for your password through pkexec
```

### Displays

Per-display rules are stored in `~/.config/graphite/monitors.conf` and written into a marked block
(`# >>> graphite displays >>>` … `# <<< graphite displays <<<`) at the end of
`~/.config/graphite/settings.conf` and `settings.lua`, which Hyprland already loads last.
Changing another setting in the Settings app keeps that block. Changes are also applied live.

### Wi-Fi passwords

The password is typed into a masked field and sent to the backend on standard input. The backend
writes it to a private (0600) temporary file for `nmcli --passwd-file` and deletes it right away,
so it never appears on a command line (`ps`) or in logs.

### Updates and rollback

The Updates page reads `graphite boot-status` (Milestone 1 boot health check) and lists Snapper
snapshots of `/`. **Update now** opens a terminal running `sudo graphite update`, which takes a
snapshot first. **Roll back** runs `pkexec graphite rollback N` after confirmation; the polkit
dialog asks for your password. Reboot afterwards. If the snapshot list is unavailable, run
`graphite snapshots` in a terminal.
