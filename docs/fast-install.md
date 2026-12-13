# Offline fast install

The ISO carries the installed system prebuilt: `/opt/graphite-image/graphite-root.sfs`.
`graphite-iso-install` copies it onto the LUKS2 + Btrfs layout instead of downloading and
installing ~1,000 packages (VM run 6: ~25 minutes for that part).

## How the image is built (tools/build-image.sh, called by build.sh)
- `pacstrap` into a scratch root with the same package set the network path installs for
  `--profile full`: `graphite/packages/base.txt` (the one base list both methods read) plus
  pipewire-jack, graphite-config, graphite-desktop, graphite-agent, graphite-gaming, graphite-dev,
  from the same pinned Arch Linux Archive day and the same signed [graphite] repo as the ISO.
  The agent model packages are in the image too, pre-extracted (the ISO repo keeps its copy for the
  live session and the network install), so the installer does not read and unpack 1.4 GB again.
- Per-machine data that no package owns is removed (package-owned paths stay, and the build fails
  if pacman -Qk finds a missing file): pacman keyring (its master key), machine-id, random seed, ssh host
  keys, the iSCSI/NVMe/BrlAPI IDs from #83's list, package cache, sync dbs, logs, initramfs images.
- Packed as a zstd squashfs (fast multi-threaded unpack; keeps owners, modes, symlinks, xattrs such
  as file capabilities). Its sha256 goes into `graphite-root.sfs.sha256`, next to it inside the
  ISO's root filesystem, so the signed ISO checksum covers both. `packages.txt` and
  `image-info.txt` record what is inside. `GRAPHITE_NO_IMAGE=1 ./build.sh` builds without it.

Why a squashfs of a fresh pacstrap and not a copy of the live system: the live root carries live-only
packages, autologin, a passwordless live user and archiso hooks; stripping those reliably is fragile and
a security risk. A clean pacstrap gives exactly what the network path would install.

## How the installer uses it
1. Step 1 verifies the sha256 before anything touches the disk. Missing or damaged image: automatic
   fallback to the network install (which then needs internet). The internet check is informational
   for an image install; being offline never stops it.
2. Step 5 unpacks the image (`unsquashfs`), moves its /boot files (kernels, microcode) to the ESP and
   makes the per-machine state the network path's pacstrap makes: a fresh pacman keyring
   (`pacman-key --init/--populate`), a new machine-id (`systemd-machine-id-setup`, at install time
   like pacstrap does, so first boot does not run systemd's first-boot presets), new iSCSI/NVMe/BrlAPI
   IDs, and the live mirrorlist.
3. Everything after that is the same as before: fstab, crypttab/GRUB cmdline, keyring package, the
   signed [graphite] repo, hostname, user, locale, `install.sh --no-packages` (services, Snapper,
   configs), bootloader, initramfs, post-install checks and /var/log/graphite-install.log.
- `--profile desktop`: the image holds the full set; graphite-gaming and graphite-dev are removed
  offline with `pacman -Rns`.
- `--nvidia`: the driver is downloaded from the same archive day (needs internet). Offline, the install
  continues with nouveau and says how to add the driver later.
- A fresh install has the ISO's package versions; run `graphite update` afterwards (same as before:
  the network path also installed from the ISO's pinned archive day).

## Network install (fallback)
`graphite-iso-install --network-install`, the installer window's "Download (slow, needs internet)"
button, or answers `method=network`. Also chosen automatically without a valid image.

## Timing
The installer prints `GRAPHITE-INSTALL-TIMING: method=... total=Ns steps 1:Ns 2:Ns ...` at the end.

## Speed notes (after VM run 7)
- Step 8: run 7 spent about 245 s installing the model packages from the ISO repo (signature check and
  unpack of 1.4 GB) and 81 s removing gaming/dev for --profile desktop. The models now come with the
  image, and the desktop profile skips those files while copying (desktop-exclude.txt, built with the
  image), then drops the packages from the local db (pacman -Rns --dbonly).
- Step 10: one mkinitcpio per kernel preset, in parallel (same presets and HOOKS as mkinitcpio -P).
- Squashfs: zstd level 19 with 1 MiB blocks. zstd unpacks at about the same speed at every level, so a
  high level only costs build time. The live squashfs stores the image uncompressed
  (mksquashfs -action uncompressed@name(graphite-root.sfs)) instead of an xz pass over it, which took
  about 10 hours of the first fast-install build.
- Step 1 hashes the whole image (sha256) before the disk is touched. In the emulated VM that took 82 s;
  CPUs with SHA extensions do it in seconds.
