# What is tested, and how updates reach you

## Where updates come from
- **Arch packages** (core, extra, multilib): the ISO and the first install use one pinned Arch Linux
  Archive day (`GRAPHITE_SNAPSHOT`, default in `build.sh`). After the install, pacman is switched back to
  the **live Arch mirrors**, so security fixes keep flowing. Installed systems follow live Arch.
- **Graphite packages** (`graphite-config`, `graphite-keyring`, the meta-packages, the agent): the signed
  `[graphite]` repo, listed after the Arch repos. New builds go to the **testing** channel first, then are
  **promoted** to stable (docs/package-repo.md).
- `graphite update` is the only updater: Arch news, a labelled Snapper pre-update snapshot, `pacman -Syu`,
  migrations, pacnew report, `arch-audit -u`. Undo with `graphite rollback N` (docs/recovery.md).
- **If the pre-update snapshot fails, `graphite update` stops before pacman runs** (exit 1, "Nothing was
  changed"), because without it `graphite rollback` could not undo the update. Fix Snapper (`graphite doctor`,
  `sudo snapper -c root list`, free disk space) or run `graphite update --allow-no-snapshot` to update anyway
  (loud warning, no undo point). Systems with no Snapper root config (non-Btrfs installs) print a notice and
  update normally. `tests/update-snapshot-check.sh` pins this (no VM).
- After `snapper create` reports a number, `graphite update` checks that the snapshot is really in
  `snapper -c root list` before pacman runs. If it isn't (or the list fails), the update stops the same
  way; `--allow-no-snapshot` still overrides.

## What a test run does and does not tell you
| Profile (tests/README.md) | Covers | Does not cover |
|---|---|---|
| `desktop` (~95 min) | install, `graphite update` against live Arch, snapshot and rollback boots, every smoke check | other hardware; Arch packages released after the run |
| `quick` (~55 min) | install, one boot, core selftest, core desktop smoke | `graphite update` unless `--checks update` is added; rollback; heavy smoke |
| `quick --checks update` | the above plus `graphite update` / `pacman -Syu` against live Arch (~8 min more) | rollback; heavy smoke |
| `--packages` (package-only) | one injected Graphite package on the last good ISO | the live-Arch update path unless combined with `update` |

We **test, we do not hold back Arch.** A passing run says: this Graphite commit installed and updated
against live Arch **on that day**. Arch moves daily; a later Arch update may not have been tested. The
safety net for that is the pre-update snapshot and rollback, not a delay.

## Last tested
`docs/last-tested.md` lists passing runs (date, commit, profile, checks, ISO, archive day, whether
`graphite update` ran against live Arch). After a run passes, record it by hand:
```sh
tools/record-tested.sh desktop --iso graphite-YYYY.MM.DD-x86_64.iso
tools/record-tested.sh quick --checks core,desktop,repo,update --note 'testing channel'
```
It writes only that file, needs a clean tree, and never runs tests or publishes.

## Gates
- **ISO release:** a passing `desktop` run, as today.
- **Promoting a Graphite-package build from testing to stable:** a passing run that included the update
  path, at least `quick --checks update` (or `--packages <the package> --checks update`). The gate is
  Mathias's call (see the PR notes); change it here if he picks another.
- Any promote and any release still needs Mathias's OK.

Security fixes use the fast path in docs/security-playbook.md.

## Before anything changes: lock and free space

`graphite update` checks two things before the snapshot and before pacman, and stops with nothing
changed if either fails:

- **pacman lock** (`/var/lib/pacman/db.lck`): if pacman is running, wait for it. If no pacman is running,
  the lock is left over from an interrupted run; `graphite update` does not delete it for you. Close any
  other package tool or installer, then `sudo rm /var/lib/pacman/db.lck` and run the update again.
  `graphite doctor` reports a stale lock and runs `pacman -Dk` (database consistency).
- **free space**: at least 3 GiB on `/` (download + snapshot) and 200 MiB on `/boot` (kernel + initramfs).
  Free space with `sudo paccache -rk1` or by deleting old snapshots (`graphite snapshots`,
  `sudo snapper -c root delete N`).

Test: `tests/update-preflight-check.sh`.

## Keyrings and partial upgrades

`graphite update` refreshes the package databases once. It first updates the keyrings that are
installed (`archlinux-keyring`, `graphite-keyring`) with `pacman -Sy --needed`, then runs `pacman -Su`
against the same databases, with no second refresh. pacman checks every signature before it installs
anything, so a new or rotated key has to land before the packages signed with it. If the keyring step
fails, the update stops there. Test: `tests/update-keyring-check.sh`.

## Cleaning up after a rollback

`graphite rollback N` preserves the previous root subvolume as `@.before-rollback-<timestamp>` on the top-level Btrfs volume (`subvolid=5`). Once you confirm the rolled-back system works, reclaim space by removing old `@.before-rollback-*` subvolumes as described in [docs/recovery.md](recovery.md#5-cleaning-up).

## After the reboot: boot health check

When `graphite update` finishes, it records a pending boot check in `/var/lib/graphite/update-state`
(`pre_snapshot`, `timestamp`, `target_kernel`, `status=pending`, `boot_attempts=0`) and refreshes the
GRUB snapshot menu. On the next boot, `graphite-boot-check.service` runs after `multi-user.target`:

- **healthy** (installed root `@`, `/` writable, journal readable, D-Bus and a network manager active,
  no failed systemd units): the state becomes `verified`.
- **unhealthy**, or the boot came from a snapshot in the GRUB snapshot menu: the state becomes `failed`
  with the reason, and the journal (and a wall message) says how to recover:
  `graphite rollback N` with the pre-update snapshot, or picking snapshot N in the GRUB snapshots submenu.

`graphite boot-status` shows whether this boot is the installed root or a GRUB snapshot, whether `/` is
writable, and the last update's status (`pending`, `verified`, `failed`, `rolled-back`) with its undo
snapshot. `graphite doctor` includes the same block, and `graphite logs` puts `boot-status.txt` and
`update-state.txt` in the diagnostic bundle. `graphite rollback N` marks the state `rolled-back`.

The check never blocks or fails the boot, and it never rolls back by itself. See [recovery.md](recovery.md).
Systems installed before this feature get the service enabled when `graphite-config` is upgraded.

Test: `tests/bootable-snapshots-check.sh` (no VM).
