# Live ISO security defaults

The live ISO is a throw-away session for trying Graphite and running the installer. Its defaults
are chosen so that nothing on the network can log in to it.

| Setting | Live ISO | Why |
|---|---|---|
| `root` and `graphite` passwords | empty (local only) | Needed for the lock screen, polkit prompts and `su` in the live session. Nothing on the network accepts them (see SSH). |
| SSH (`sshd`) | **off** (not enabled) | Start it yourself with `sudo systemctl start sshd`. |
| SSH empty passwords | forbidden (`PermitEmptyPasswords no`) | The live user's password is empty until you set one. |
| SSH root login | keys only (`PermitRootLogin prohibit-password`) | No root password login. |
| SSH password login | allowed for `graphite` once you set a password with `passwd` | Remote installs from another computer. |
| Docker | **off** (not enabled), live user not in the `docker` group | A docker group member is root. |
| `sudo` | no password for the `wheel` group (`airootfs/etc/sudoers.d/g-wheel`) | The installer runs `sudo -n graphite-iso-install`, and GUI actions such as `graphite apps install` have no terminal to type a password in. The password is empty anyway, so a prompt would add nothing locally. |
| Autologin | `graphite` in SDDM (the desktop); on tty1 only as a text fallback, also as `graphite` (not root) | `sddm.service` has `Conflicts=getty@tty1.service`, so the tty1 getty only runs when the desktop did not start. archiso's `script=` boot hook (`.automated_script.sh`, which relied on a root tty1 login) is removed. |
| `graphite-autorun` | runs only if `graphite.autorun=URL` is on the kernel command line; http/https only (no `file://`, `ftp://`) | The QEMU test harness drives every install through it, and it is part of the shipped ISO so the harness tests what ships. Anyone who can edit the boot command line already controls the live system (`init=/bin/sh`), so it adds no new access. |

The installed system is different: root is locked, `sudo` asks for your password
(`graphite/system/etc/sudoers.d/10-graphite-wheel`), and the installer does not enable an SSH server.

`tests/live-iso-check.sh` (no VM) pins these defaults.
