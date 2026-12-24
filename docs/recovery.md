# Nessalk recovery guide

Nessalk's root is Btrfs (flat layout: `@` = `/`, `@home`, `@snapshots`, …) inside LUKS2.
Snapper takes snapshots of `/`, and grub-btrfs adds them to the boot menu. `/home` is **not** rolled back.

## When are snapshots taken
| When | Type | Description |
|---|---|---|
| `nessalk update` starts | pre | `nessalk update YYYY-MM-DD_HH:MM` (printed as `pre-update snapshot: #N`). If it cannot be taken the update stops; `nessalk update --allow-no-snapshot` overrides |
| every pacman transaction (snap-pac) | pre/post pair | the pacman command line |
| `nessalk rollback N` | single | `before rollback to N` |
| timeline (if snapper-timeline.timer is enabled) | single | hourly/daily, cleaned by snapper-cleanup |

List them with `nessalk snapshots` (or `sudo snapper -c root list`).

## 1. An update broke something, but the system still boots
```sh
nessalk snapshots                # find the "nessalk update …" pre snapshot, e.g. #12
nessalk rollback 12              # @ becomes a copy of #12; the old root is kept as @.before-rollback-<time>
reboot
```
Your home directory is untouched.

## 2. The system does not boot to the desktop
1. In GRUB pick **Nessalk snapshots**, then the snapshot (newest first), then a kernel.
   It boots **read-only** (overlay), so you can look around but changes are lost.
2. Log in and make it permanent: `nessalk rollback <that number>`, then `reboot`.
3. Still broken? In GRUB, pick the **LTS kernel** entry. The kernels live on the ESP (`/boot`), which snapshots do not cover.

## 3. Kernel mismatch after a rollback
`nessalk rollback` warns when the snapshot's `/usr/lib/modules` differs from the kernel on `/boot`.
After rebooting, run `sudo pacman -S linux linux-lts`, or boot the LTS entry first.

## 4. Nothing boots (live ISO rescue)
```sh
# boot the Nessalk ISO, then:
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
- `nessalk update` takes a labelled pre-update snapshot
- snap-pac pairs are created
- the GRUB snapshot submenu boots read-only
- `nessalk rollback` restores `@` as writable (`ro=false`), accepts writes on `/`, and removes a package installed after the snapshot
- grub-btrfs entries still exist after a rollback

`--profile quick` is a shorter developer path: one install, one boot, and the core selftest. It does **not** verify snapshot boot or rollback. See [tests/README.md](../tests/README.md).

## If nessalk update fails part-way

When `pacman -Syu` fails inside `nessalk update`, it stops, skips migrations and prints:

1. the pacman error to read (network or mirror errors: run `nessalk update` again);
2. `nessalk doctor` for lock or database problems;
3. the rollback command for this update's pre-update snapshot, `nessalk rollback N`, then reboot. If the
   system does not boot, choose snapshot N in the GRUB snapshot menu and roll back from there.

Do not reboot a half-applied update unless you rolled back: the kernel on /boot (not snapshotted) may not
match the modules on /. Test: `tests/update-recovery-check.sh`.

## Boot health check and `nessalk boot-status`

After `nessalk update`, the next boot is checked by `nessalk-boot-check.service`. Run

```sh
nessalk boot-status
```

to see:

- `boot:` whether you are on the installed root (`@`) or on a snapshot booted from the GRUB submenu.
  A snapshot boot is **temporary** (read-only snapshot plus a RAM overlay; changes are lost on reboot).
  Make it permanent with `sudo nessalk rollback <that number>`, then reboot.
- `last update:` `pending` (not rebooted/checked yet), `verified`, `failed` (with the reason and the
  recovery commands) or `rolled-back`.
- `undo snapshot:` the pre-update snapshot of the last update.

If the update is `failed`, go back with `nessalk rollback N` (N = the undo snapshot) and reboot. If the
desktop does not start, reboot, pick **Nessalk snapshots** in GRUB, choose snapshot N and a kernel, log in,
then run `sudo nessalk rollback N` and reboot. The GRUB snapshot menu is refreshed by `grub-btrfsd` and
also by `nessalk update` and `nessalk rollback`.
