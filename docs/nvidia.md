# NVIDIA graphics on Graphite

Graphite picks the NVIDIA driver by **GPU generation**, because NVIDIA's open kernel modules (the only
NVIDIA driver in Arch's official repos) do not support older cards.

| Your GPU | What Graphite installs | Why |
|---|---|---|
| Turing and newer: GTX 16xx, RTX 20xx/30xx/40xx/50xx | `nvidia-open` (kernel `linux`) and `nvidia-open-lts` (kernel `linux-lts`), plus `nvidia-utils`, `lib32-nvidia-utils`, `nvidia-settings` | Official packages, prebuilt, no compiling. Both kernels the installer ships get a module, so the LTS fallback entry in the boot menu still has graphics. |
| Turing and newer **and** another kernel such as `linux-zen` | `nvidia-open-dkms` plus `<kernel>-headers` for every installed kernel | DKMS builds the module for each kernel at update time (slower updates). `graphite gpu setup` swaps the prebuilt packages for it. |
| Maxwell, Pascal, Volta (GTX 7xx/9xx/10xx, Titan V) and older | nothing from NVIDIA; the open-source **nouveau** driver (Mesa) | The open modules need Turing or newer. Their proprietary legacy drivers (`nvidia-580xx-dkms`, `nvidia-470xx-dkms`, ...) are only in the AUR; Graphite does not install AUR packages. You can install one yourself from the AUR. |
| No NVIDIA GPU, AMD, Intel, virtual machines | Mesa stack, no NVIDIA packages | |

## How it behaves
- The graphical installer turns "NVIDIA driver" **on** by default only for Turing or newer cards
  (`graphite gpu nvidia-support` prints `modern`, `legacy` or `none`).
- `graphite-iso-install --nvidia` on a PC whose only NVIDIA GPUs are older than Turing installs without
  the NVIDIA driver and says why. With no NVIDIA GPU detected the flag is kept (for example when
  preparing a disk for another PC).
- `graphite gpu status | plan | setup` shows and applies the same choice on an installed system.
- Wayland needs `nvidia_drm.modeset=1`; the Arch `nvidia-utils` package enables it (and `fbdev`) by default
  for driver 560 and newer, so Graphite sets no extra kernel parameter.

## Sources
- Arch wiki, NVIDIA > Installation (driver per GPU family, `nvidia-open-lts`, `nvidia-open-dkms`, legacy AUR drivers): https://wiki.archlinux.org/title/NVIDIA
- NVIDIA open GPU kernel modules, supported GPUs (Turing and later): https://github.com/NVIDIA/open-gpu-kernel-modules
- Arch package pages checked Dec 2026: `nvidia-open`, `nvidia-open-lts`, `nvidia-open-dkms`, `nvidia-utils`, `lib32-nvidia-utils`, `nvidia-settings` are in `extra`/`multilib`; `nvidia-580xx-dkms` is not in the official repos.

## What is and is not tested
- Verified on the box (no GPU needed): the generation rule, the per-kernel package plan, the installer default and the
  `--nvidia` guard, against lspci fixtures (`tests/gpu-check.sh`).
- **Not tested on real hardware**: that the module loads, Hyprland starts on the NVIDIA GPU, hybrid
  Intel+NVIDIA laptops, suspend/resume, the LTS boot entry with an NVIDIA card. See the NVIDIA section of
  `docs/hardware-test-checklist.md`.

## Wayland, suspend and resume (applied by `graphite power setup`)
`sudo graphite power setup` (also run by the installer and on `graphite-config` upgrades) configures
NVIDIA **only when an NVIDIA GPU is present and an NVIDIA driver is installed**. On AMD, Intel and
virtual machines it writes nothing NVIDIA-related and removes Graphite's NVIDIA files if they exist.

| GPU class (`graphite power gpu-class`) | What is applied |
|---|---|
| `nvidia`: Turing or newer, no other GPU | modprobe `nvidia_drm modeset=1 fbdev=1` and `nvidia NVreg_PreserveVideoMemoryAllocations=1`; the same modeset options on the kernel cmdline; NVIDIA modules in the initramfs; `nvidia-suspend`, `nvidia-resume`, `nvidia-hibernate` enabled; Hyprland: hardware cursors off, `LIBVA_DRIVER_NAME=nvidia`, `__GLX_VENDOR_LIBRARY_NAME=nvidia` |
| `hybrid`: Intel/AMD iGPU + Turing or newer NVIDIA | same kernel/suspend settings and hardware cursors off, but **no** forced NVIDIA VA-API/GLX vendor, so the laptop display driven by the iGPU keeps working |
| `legacy`: NVIDIA older than Turing | nothing (stays on nouveau) |
| `none` | nothing |

The Hyprland settings live in `/etc/graphite/hypr-nvidia.conf` (and `.lua` for Hyprland >= 0.57). The
shipped configs load them; they are empty on machines without NVIDIA. Existing users get the load line
through a migration.

## Laptops
A machine is treated as a laptop when it has a battery or its DMI chassis type is a notebook,
laptop, convertible or tablet. Laptops get `/etc/systemd/logind.conf.d/90-graphite-laptop.conf`:
closing the lid suspends (also on AC power), a docked laptop with the lid closed stays awake.
`upower`, `brightnessctl` and `power-profiles-daemon` are already installed; no second power manager is added.

```
graphite power                     status: profile, battery, laptop/desktop, GPU class, NVIDIA sleep services, lid
graphite power profile             current profile
graphite power profile power-saver|balanced|performance
sudo graphite power setup          apply the NVIDIA + laptop settings for this machine (idempotent)
```
Not tested on real NVIDIA or laptop hardware yet.
