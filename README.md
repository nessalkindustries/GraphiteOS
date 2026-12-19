# Graphite

An opinionated Arch Linux + **Hyprland** system for **gaming** and **programming**.
The palette is graphite and dark grey with a single teal accent (`#5eead4`).

Graphite has two install paths, and both come from one source tree, `graphite/`:
1. **ISO.** The archiso profile in this repo embeds `graphite/` at `/opt/graphite`. The live session is set up by `install.sh --live`. `sudo graphite-iso-install` runs Graphite's own disk installer (fast image copy by default, or `--network-install` via pacstrap), copies `/opt/graphite` into the new system and runs `install.sh` there.
2. **Install script on top of Arch.** Run `sudo ./graphite/install.sh --user "$USER"` from a checkout. Your user is not added to the `docker` group (members of it are root without a password); pass `--docker-group` if you want it. Re-running never removes an existing membership. `graphite/boot.sh` is a bootstrap helper that clones the public repo (`https://github.com/nessalkindustries/GraphiteOS`) to `/opt/graphite` and runs `install.sh`.

Contributing with an AI agent? Read [GRAPHITE_AI_ENGINEERING_PROTOCOL.md](GRAPHITE_AI_ENGINEERING_PROTOCOL.md) first.

## Layout
| Path | Purpose |
|---|---|
| `graphite/install.sh` | Installer entry point. Runs the phases `install/{preflight,packages,system,config,post-install}.sh` |
| `graphite/bin/` | `graphite` CLI, `graphite-migrate`, `graphite-iso-install`, wallpaper/welcome helpers |
| `graphite/config/` | Default dotfiles: Hyprland, Quickshell bar, launcher (Super+Space: apps, `=` calculator, `>` commands; Waybar opt-out falls back to rofi) and notifications (popups, center on Super+N, do-not-disturb on Super+Shift+N or `graphite-notify dnd`; mako with the Waybar opt-out), control center (Super+A or a click on the bar status group: volume, brightness, Wi-Fi, Bluetooth, power profile, light/dark theme; `graphite-control`), Settings app (Super+I: theme, bar, scale, keyboard, pointer, Wi-Fi, about; `graphite-settings`), first-boot setup (theme, wallpaper, privacy, optional profiles, optional Performance kernel (linux-zen) unchecked by default — it appears under GRUB Advanced options and linux stays the default; Secure Boot hint; opens at the first login until finished, `graphite firstboot open`), GPU driver auto-setup (`graphite gpu status|plan|setup`: Intel/AMD Mesa+Vulkan+VA-API, NVIDIA Turing+ nvidia-open, older NVIDIA on nouveau), low-latency audio (`graphite audio default|lowlatency [Q]`: PipeWire quantum presets, rtkit, realtime group), performance options (`graphite perf kernel zen|remove-zen`, `graphite perf tune gaming|default`: opt-in linux-zen next to linux/linux-lts, also offered as an unchecked checkbox in first-boot setup; sysctl + power-profile preset), workload profiles (`graphite profile gaming|creator|dev|nvidia`: Steam/Proton + gamescope login session, OBS with PipeWire capture and VA-API/NVENC), local settings sync (`graphite sync export|import`: theme, keybinds and configs to a tarball, USB folder or git repo; no cloud, never keys or passwords), theme store (`graphite theme browse|install|remove`, Settings > Theme store: graphite-theme-* packages from the signed repo), graphical installer (opens on the live ISO, `graphite installer open`: disk, account, LUKS passphrase, region, summary, progress; drives `graphite-iso-install`, secrets passed by 0600 files), app store (Settings > Apps, `graphite apps list|search|install|remove|flathub`: curated list + search over the Arch repos and optional Flathub), offline assistant (Super+Shift+A, `graphite-agent`: local Qwen3.5-2B on llama.cpp, read-only tools, notes, changes only after you approve them with snapshot undo, offline voice on Super+Alt+A with whisper.cpp + RHVoice; models in the graphite-agent-model and graphite-agent-voice-model packages; docs/agent.md), rofi, kitty, MangoHud. This is the only copy in the repo. |
| `graphite/packages/*.txt` | desktop / graphics / gaming / dev / nvidia package lists. They are used by both the ISO and install.sh. |
| `graphite/themes/*/colors.toml` | Theme palettes (`graphite theme set NAME`, Super+T). `graphite theme from-wallpaper IMAGE [--light]` extracts a palette from any image offline (`graphite-palette`, Pillow) into the user theme `wallpaper` and applies it. |
| `graphite/migrations/<unix-ts>.sh` | Idempotent update scripts, run once per user by `graphite update` |
| `graphite/assets/` | Wallpaper, SDDM theme, os-release |
| `profiledef.sh`, `packages.x86_64`, `airootfs/`, `grub/`, `syslinux/`, `efiboot/` | archiso (releng) profile. `packages.x86_64` holds only the releng base. |
| `build.sh` | Stages a temp profile, adds `graphite/`, its package lists and its assets, then runs mkarchiso |
| `test-qemu.sh` | Headless QEMU boot test |

## Using Graphite
```sh
graphite help            # command center
graphite update          # Arch news check, snapshot, pacman -Syu, pending migrations
graphite migrate --pending
graphite keybinds
```
Configs live in `~/.config` and belong to you. If you re-run the installer, any file you changed is kept as `<file>.bak.<timestamp>`.

## Build and test
```sh
./build.sh [--nvidia]              # on Arch, as root, with archiso
./build.sh --container [--nvidia]  # any Linux with podman/docker (privileged)
./test-qemu.sh bios 240            # serial log + screenshot in out/
```

The QEMU install harness is `tests/qemu-install.py`. `--profile desktop` (the default) is the full release run and is **REQUIRED before any release**. `--profile quick` and `--packages` (reuse a last-good ISO and inject a locally built package) are shorter developer paths. See [tests/README.md](tests/README.md) for when to use each and for expected run times.

## License

Copyright (C) 2026 Mathias Klassen / Nessalk Industries.
Graphite is free software, licensed under the GNU General Public License v3.0 or later (GPL-3.0-or-later). See [LICENSE](LICENSE).
