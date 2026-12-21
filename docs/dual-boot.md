# Dual-boot: install Graphite alongside another system

By default the installer erases the whole disk. The **dual-boot / free-space** mode keeps every
existing partition (for example Windows), puts Graphite into **unallocated free space**, and reuses the
existing EFI System Partition (ESP). Nothing that already exists is wiped, resized, moved or formatted.

## Before you start
1. **Back up** the other system. Partitioning is safe by design, but a backup is the only real safety net.
2. In Windows, turn off **BitLocker** (or have the recovery key ready) and **Fast Startup**, then shrink
   the Windows partition with *Disk Management* to leave **unallocated** space. Graphite never shrinks
   partitions itself.
3. Boot the Graphite ISO in **UEFI** mode.

## Requirements (checked before anything is written)
| Check | Requirement | If not met |
|---|---|---|
| Partition table | GPT (UEFI) | refused: MBR/BIOS disks are not supported for dual-boot |
| EFI System Partition | GPT type EF00, FAT, at least 100 MiB | refused: no usable ESP |
| Free space on the ESP | at least **512 MiB free** | refused: Graphite keeps its kernels and initramfs images on the ESP (`/boot`), and a typical Windows ESP of 100 MiB has no room for them |
| Unallocated space | one contiguous region of at least the normal minimum install size (install image size + 3 GiB, otherwise 16 GiB) | refused: free space too small |

The 512 MiB ESP rule means dual-boot works on disks whose ESP is large (many Linux installs and some
OEM setups use 260 MiB to 1 GiB, but it must also have 512 MiB *free*). A stock Windows ESP of 100 MiB
is refused rather than risk filling it. Enlarging an ESP is not done by Graphite.

## Using it
Graphical installer: on the **Disk** page choose **Install alongside (keep existing systems)**, then pick
the disk. The page shows whether dual-boot is possible and why not.

Command line (live ISO, as root):
```
graphite-iso-install --disk /dev/nvme0n1 --probe-dual-boot          # read-only check, prints the plan
graphite-iso-install --disk /dev/nvme0n1 --mode dual-boot --user NAME --yes ...
# same thing: --install-mode free-space
```
`--probe-dual-boot` prints `key=value` lines (`eligible=yes|no`, `reason=`, `detail=`, the partitions,
the free gaps, `esp_free_bytes`) and exits 0 when the disk is eligible.

## What the install does
- Checks the layout again right before writing.
- Adds **one** new partition (Linux LUKS, label `GraphiteRoot`) inside the largest unallocated region,
  aligned to 1 MiB, with `sfdisk --append`. It refuses if the range overlaps an existing partition and
  verifies afterwards that every existing partition is unchanged.
- LUKS2 + Btrfs on that new partition, same as a whole-disk install.
- Mounts the existing ESP at `/boot` **without formatting it** and adds the kernels next to the other
  system's files.
- Installs GRUB as the UEFI entry **Graphite** (`EFI/Graphite/grubx64.efi`). The fallback loader
  `EFI/BOOT/BOOTX64.EFI` is left alone if it already exists, because it may belong to the other system.
- Enables `GRUB_DISABLE_OS_PROBER=false` so the GRUB menu lists Windows Boot Manager and other Linux
  systems. `os-prober` and `ntfs-3g` are in the base package list; an install from an older ISO image
  downloads them when online, and otherwise prints how to add them later.
- If the install fails after creating its partition, it removes only that new partition.

Pick Graphite or the other system in the firmware boot menu, or from the GRUB menu.

## Status
Tested on the box with fixture layouts and loop devices (partition safety, refusals, os-prober setting).
**Not yet tested by booting a real dual-boot install in a VM or on hardware.**
