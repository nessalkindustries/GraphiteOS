# Graphite Store

Graphite Store is the Quickshell app store for GraphiteOS. It offers curated apps from the
official Arch repositories (pacman) and from Flathub (Flatpak), plus one-click **Gaming**,
**Developer** and **Creator** bundles. Before anything is installed or removed it takes a
labelled Btrfs snapshot, so the change can be undone.

## Opening it

- `graphite-store` or `graphite store` opens the window (toggle with `graphite-store toggle`).
- The **Graphite Store** launcher entry (`/usr/share/applications/graphite-store.desktop`).
- `graphite store <command>` and `graphite-store <command>` pass backend commands through, e.g.
  `graphite store bundles`.

The window has a sidebar (Featured, Bundles, Browsers & Comms, Development, Gaming, Creative,
Utilities, Installed), a live search bar, app cards with an **Arch** / **Flatpak** source badge
and Install / Remove buttons, and bundle cards with an "n / m installed" pill and progress bar.
It follows the current theme (`Colors.qml`, written by `graphite-theme`) and shows the Design 3
GraphiteOS mark: the light variant on dark themes, the dark variant on light themes.

## Catalog

`/usr/share/graphite/assets/store/catalog.json` (source: `graphite/assets/store/catalog.json`)
lists every curated app with `id`, `name`, `summary`, `category`, `source` (`pacman` or
`flatpak`), `package`, `icon` and `description`, plus the bundles. Package names are checked
against `^[a-z0-9@._+-]+$` (pacman) and `^[A-Za-z0-9_.-]+\.[A-Za-z0-9_.-]+$` (Flatpak); entries
that fail are ignored.

### Bundles

| Bundle | Packages |
| --- | --- |
| Gaming (`bundle-gaming`) | steam, lutris, mangohud, lib32-mangohud, gamemode, lib32-gamemode, wine, winetricks, gamescope, discord (the `graphite-gaming` stack + Discord) |
| Developer (`bundle-developer`) | code, docker, docker-compose, git, ripgrep, fd, lazygit, tmux |
| Creator (`bundle-creator`) | obs-studio, gimp, inkscape, blender, kdenlive, audacity |

A bundle installs only the packages that are missing, in one pacman transaction, after one snapshot.

## Backend: `graphite-store-backend`

The window never calls pacman, flatpak or snapper itself. It calls `graphite-store-backend`,
which validates every input and prints one JSON object (`{"ok": true, ...}` or
`{"ok": false, "error": "..."}`; exit 2 = invalid input, 1 = action failed). All commands run as
argument lists, never through a shell.

| Command | What it does |
| --- | --- |
| `catalog [--category CAT] [--query Q]` | curated apps and bundles with live `installed` status (`pacman -Qq`, `flatpak list --app --columns=application`) |
| `bundles` | the three bundles with `installed_count` / `total_count` |
| `search QUERY` | curated matches + `pacman -Ss` + `flatpak search` (skipped when Flatpak/Flathub is missing or offline) |
| `plan install\|remove ID` | preview for the confirmation dialog: packages, exact commands, snapshot label |
| `install ID [--dry-run] [--no-snapshot]` | snapshot, then `pkexec pacman -S --needed --noconfirm` or `flatpak install --user -y flathub` |
| `remove ID [--dry-run] [--no-snapshot]` | snapshot, then `pkexec pacman -Rs --noconfirm` or `flatpak uninstall --user -y` |
| `enable-flatpak [--dry-run]` | installs `flatpak` if missing (pkexec) and adds the Flathub remote for the user |
| `status` | pacman / Flatpak / Flathub / Snapper availability |

`ID` is a catalog id (`blender`), a bundle id (`bundle-gaming`), a pacman name (`htop`,
`pacman:htop`) or a Flathub app id (`com.spotify.Client`, `flatpak:com.spotify.Client`).
Ids with spaces, shell metacharacters, a leading `-` or `.`, or `..` are rejected.
`--dry-run` returns the planned commands and snapshot label and changes nothing.

## Snapshots before every change

1. The confirmation dialog shows the snapshot that will be taken, e.g.
   `graphite-store: install Blender`, and the exact commands.
2. `pkexec snapper -c root create -c number -p -d "graphite-store: install <name>"` (polkit asks
   for the password). The snapshot number is checked against `snapper -c root list`.
3. Only then does the install or removal run.
4. If the snapshot fails or is cancelled, **nothing is installed or removed**.
   `--no-snapshot` skips it on purpose. If Snapper has no root config (non-Btrfs installs), the
   action goes ahead and the result says that no snapshot was taken.
5. Undo: Settings > Updates & Snapshots, `graphite snapshots`, `graphite rollback N`, or the
   GRUB "Graphite snapshots" menu.

Flatpak apps are installed per user (`--user`), like `graphite apps`, so they need no root; the
snapshot still records the system state before the change.

Protected GraphiteOS system packages (`/usr/share/graphite/protected-packages`, e.g. `python`,
`systemd`, `hyprland`) cannot be removed from the store.

## Packaging

`graphite-config` ships `graphite-store`, `graphite-store-backend`, the catalog, the `.desktop`
file and `/etc/skel/.config/quickshell/graphite-store/shell.qml`. Existing users get the store
window through migration `1798012800.sh`. Tests: `tests/store-check.sh`.
