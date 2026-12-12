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
| Autologin | root on tty1, `graphite` in SDDM | Standard live-ISO behaviour; needs physical access. |
| `graphite-autorun` | runs only if `graphite.autorun=URL` is on the kernel command line | QEMU test harness hook; physical or boot-menu access needed. |

The installed system is different: root is locked, `sudo` asks for your password
(`graphite/system/etc/sudoers.d/10-graphite-wheel`), and the installer does not enable an SSH server.

`tests/live-iso-check.sh` (no VM) pins these defaults.
