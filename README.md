# Nessalk

An opinionated Arch Linux + **Hyprland** system for **gaming** and **programming**.
The palette is nessalk and dark grey with a single teal accent (`#5eead4`).

Nessalk has two install paths, and both come from one source tree, `nessalk/`:
1. **ISO.** The archiso profile in this repo embeds `nessalk/` at `/opt/nessalk`. The live session is set up by `install.sh --live`. `sudo nessalk-iso-install` runs Nessalk's own disk installer (fast image copy by default, or `--network-install` via pacstrap), copies `/opt/nessalk` into the new system and runs `install.sh` there.
2. **Install script on top of Arch.** Run `sudo ./nessalk/install.sh --user "$USER"` from a checkout. Your user is not added to the `docker` group (members of it are root without a password); pass `--docker-group` if you want it. Re-running never removes an existing membership. `nessalk/boot.sh` is a bootstrap helper that clones the public repo (`https://github.com/nessalkindustries/NessalkOS`) to `/opt/nessalk` and runs `install.sh`.

Contributing with an AI agent? Read [NESSALK_AI_ENGINEERING_PROTOCOL.md](NESSALK_AI_ENGINEERING_PROTOCOL.md) first.

## Layout
| Path | Purpose |
|---|---|
| `nessalk/install.sh` | Installer entry point. Runs the phases `install/{preflight,packages,system,config,post-install}.sh` |
| `nessalk/bin/` | `nessalk` CLI, `nessalk-migrate`, `nessalk-iso-install`, wallpaper/welcome helpers |
| `nessalk/config/` | Default dotfiles: Hyprland, Quickshell bar, launcher (Super+Space: apps, `=` calculator, `>` commands; Waybar opt-out falls back to rofi) and notifications (popups, center on Super+N, do-not-disturb on Super+Shift+N or `nessalk-notify dnd`; mako with the Waybar opt-out), control center (Super+A or a click on the bar status group: volume, brightness, Wi-Fi, Bluetooth, power profile, light/dark theme; `nessalk-control`), Settings app (Super+I: theme, bar, scale, keyboard, pointer, Wi-Fi, about; `nessalk-settings`), first-boot setup (theme, wallpaper, privacy, optional profiles, optional Performance kernel (linux-zen) unchecked by default — it appears under GRUB Advanced options and linux stays the default; Secure Boot hint; opens at the first login until finished, `nessalk firstboot open`), GPU driver auto-setup (`nessalk gpu status|plan|setup`: Intel/AMD Mesa+Vulkan+VA-API, NVIDIA Turing+ nvidia-open, older NVIDIA on nouveau), low-latency audio (`nessalk audio default|lowlatency [Q]`: PipeWire quantum presets, rtkit, realtime group), performance options (`nessalk perf kernel zen|remove-zen`, `nessalk perf tune gaming|default`: opt-in linux-zen next to linux/linux-lts, also offered as an unchecked checkbox in first-boot setup; sysctl + power-profile preset), workload profiles (`nessalk profile gaming|creator|dev|nvidia`: Steam/Proton + gamescope login session, OBS with PipeWire capture and VA-API/NVENC), local settings sync (`nessalk sync export|import`: theme, keybinds and configs to a tarball, USB folder or git repo; no cloud, never keys or passwords), theme store (`nessalk theme browse|install|remove`, Settings > Theme store: nessalk-theme-* packages from the signed repo), graphical installer (opens on the live ISO, `nessalk installer open`: disk, account, LUKS passphrase, region, summary, progress; drives `nessalk-iso-install`, secrets passed by 0600 files), app store (Settings > Apps, `nessalk apps list|search|install|remove|flathub`: curated list + search over the Arch repos and optional Flathub), offline assistant (Super+Shift+A, `nessalk-agent`: local Qwen3.5-2B on llama.cpp, read-only tools, notes, changes only after you approve them with snapshot undo, offline voice on Super+Alt+A with whisper.cpp + RHVoice; models in the nessalk-agent-model and nessalk-agent-voice-model packages; docs/agent.md), rofi, kitty, MangoHud. This is the only copy in the repo. |
| `nessalk/packages/*.txt` | desktop / graphics / gaming / dev / nvidia package lists. They are used by both the ISO and install.sh. |
| `nessalk/themes/*/colors.toml` | Theme palettes (`nessalk theme set NAME`, Super+T). `nessalk theme from-wallpaper IMAGE [--light]` extracts a palette from any image offline (`nessalk-palette`, Pillow) into the user theme `wallpaper` and applies it. |
| `nessalk/migrations/<unix-ts>.sh` | Idempotent update scripts, run once per user by `nessalk update` |
| `nessalk/assets/` | Wallpaper, SDDM theme, os-release |
| `profiledef.sh`, `packages.x86_64`, `airootfs/`, `grub/`, `syslinux/`, `efiboot/` | archiso (releng) profile. `packages.x86_64` holds only the releng base. |
| `build.sh` | Stages a temp profile, adds `nessalk/`, its package lists and its assets, then runs mkarchiso |
| `test-qemu.sh` | Headless QEMU boot test |

## Using Nessalk
```sh
nessalk help            # command center
nessalk update          # Arch news check, snapshot, pacman -Syu, pending migrations
nessalk migrate --pending
nessalk keybinds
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
Nessalk is free software, licensed under the GNU General Public License v3.0 or later (GPL-3.0-or-later). See [LICENSE](LICENSE).
