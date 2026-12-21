# Graphite recovery guide

Graphite's root is Btrfs (flat layout: `@` = `/`, `@home`, `@snapshots`, …) inside LUKS2.
Snapper takes snapshots of `/`, and grub-btrfs adds them to the boot menu. `/home` is **not** rolled back.

## When are snapshots taken
| When | Type | Description |
|---|---|---|
| `graphite update` starts | pre | `graphite update YYYY-MM-DD_HH:MM` (printed as `pre-update snapshot: #N`). If it cannot be taken the update stops; `graphite update --allow-no-snapshot` overrides |
| every pacman transaction (snap-pac) | pre/post pair | the pacman command line |
| `graphite rollback N` | single | `before rollback to N` |
| timeline (if snapper-timeline.timer is enabled) | single | hourly/daily, cleaned by snapper-cleanup |

List them with `graphite snapshots` (or `sudo snapper -c root list`).

## 1. An update broke something, but the system still boots
```sh
graphite snapshots                # find the "graphite update …" pre snapshot, e.g. #12
graphite rollback 12              # @ becomes a copy of #12; the old root is kept as @.before-rollback-<time>
reboot
```
Your home directory is untouched.

## 2. The system does not boot to the desktop
1. In GRUB pick **Graphite snapshots**, then the snapshot (newest first), then a kernel.
   It boots **read-only** (overlay), so you can look around but changes are lost.
2. Log in and make it permanent: `graphite rollback <that number>`, then `reboot`.
3. Still broken? In GRUB, pick the **LTS kernel** entry. The kernels live on the ESP (`/boot`), which snapshots do not cover.

## 3. Kernel mismatch after a rollback
`graphite rollback` warns when the snapshot's `/usr/lib/modules` differs from the kernel on `/boot`.
After rebooting, run `sudo pacman -S linux linux-lts`, or boot the LTS entry first.

## 4. Nothing boots (live ISO rescue)
```sh
# boot the Graphite ISO, then:
cryptsetup open /dev/<root-partition> root          # LUKS passphrase
mount -o subvolid=5 /dev/mapper/root /mnt
ls /mnt/@snapshots                                  # numbers match `snapper list`
mv /mnt/@ /mnt/@.broken
btrfs subvolume snapshot /mnt/@snapshots/<N>/snapshot /mnt/@
rm -f /mnt/@/var/lib/pacman/db.lck
umount /mnt; reboot
```
To repair instead of rolling back, mount the subvolumes (`mount -o subvol=@ … /mnt`, plus the ESP on `/mnt/boot`), then `arch-chroot /mnt` and fix it with pacman / `grub-mkconfig -o /boot/grub/grub.cfg`.

## 5. Cleaning up
Delete old roots once you are happy:
```sh
sudo mount -o subvolid=5 /dev/mapper/root /mnt
sudo btrfs subvolume delete /mnt/@.before-rollback-*
sudo umount /mnt
```

## Verified by the test harness
`tests/qemu-install.py --profile desktop` (the full run, **REQUIRED before any release**) covers these on every run:
- `graphite update` takes a labelled pre-update snapshot
- snap-pac pairs are created
- the GRUB snapshot submenu boots read-only
- `graphite rollback` restores `@` as writable (`ro=false`), accepts writes on `/`, and removes a package installed after the snapshot
- grub-btrfs entries still exist after a rollback

`--profile quick` is a shorter developer path: one install, one boot, and the core selftest. It does **not** verify snapshot boot or rollback. See [tests/README.md](../tests/README.md).

## If graphite update fails part-way

When `pacman -Syu` fails inside `graphite update`, it stops, skips migrations and prints:

1. the pacman error to read (network or mirror errors: run `graphite update` again);
2. `graphite doctor` for lock or database problems;
3. the rollback command for this update's pre-update snapshot, `graphite rollback N`, then reboot. If the
   system does not boot, choose snapshot N in the GRUB snapshot menu and roll back from there.

Do not reboot a half-applied update unless you rolled back: the kernel on /boot (not snapshotted) may not
match the modules on /. Test: `tests/update-recovery-check.sh`.

## Boot health check and `graphite boot-status`

After `graphite update`, the next boot is checked by `graphite-boot-check.service`. Run

```sh
graphite boot-status
```

to see:

- `boot:` whether you are on the installed root (`@`) or on a snapshot booted from the GRUB submenu.
  A snapshot boot is **temporary** (read-only snapshot plus a RAM overlay; changes are lost on reboot).
  Make it permanent with `sudo graphite rollback <that number>`, then reboot.
- `last update:` `pending` (not rebooted/checked yet), `verified`, `failed` (with the reason and the
  recovery commands) or `rolled-back`.
- `undo snapshot:` the pre-update snapshot of the last update.

If the update is `failed`, go back with `graphite rollback N` (N = the undo snapshot) and reboot. If the
desktop does not start, reboot, pick **Graphite snapshots** in GRUB, choose snapshot N and a kernel, log in,
then run `sudo graphite rollback N` and reboot. The GRUB snapshot menu is refreshed by `grub-btrfsd` and
also by `graphite update` and `graphite rollback`.
