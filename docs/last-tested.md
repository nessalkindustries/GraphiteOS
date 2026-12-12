# Last tested

Passing runs only, newest last. See docs/updates.md for what each profile covers and what it does not.
"Live Arch" = `graphite update` / `pacman -Syu` ran against the live Arch mirrors that day; the ISO
install itself uses the archive day shown.

| Date | Commit | Profile | Checks | ISO | ISO archive day | Live Arch update tested | Note |
|---|---|---|---|---|---|---|---|
| 2026-11-13 | af42444 | desktop | all | graphite-2026.11.13-x86_64.iso | 2026/11/06 | yes | release run, smoke 120/0; seeded from the release record, not by the script |

## Not a pass: runs since the last row above (hardening milestone, 2026-12-12)

These did **not** pass. They are listed so nothing above is read as covering them. Nothing here is
a tested release; the 2026-11-13 row is still the last passing run.

| Date | Commit | What ran | Result |
|---|---|---|---|
| 2026-12-12 | 3220c25 + smoke tests | QEMU quick run (`--checks core,desktop,repo,update,agent,gpu,installer`), fresh ISO built from main | Live-ISO installer checks passed (live NetworkManager, offline preflight, failure cleanup, reset). The install itself failed at step 11/12: `umount: /mnt: target is busy`. Nothing after the install ran (no boot, no selftest, no smoke). |
| 2026-12-12 | f340d99 (installer from PR #59 overlaid on the same ISO) | same run | Same failure at step 11/12 after the retries added in #59, so the holder is not a process chrooted in /mnt. PR #60 (open-file holders, lazy-unmount fallback) was written after this run and has **not** been run in a VM. |

Box-only checks (no VM) that ran and passed on the merged code: see the "Box-level checks" list in
tests/README.md (including tests/finish-umount-check.sh, 15 checks). Packages graphite-config
0.3.0-34 and graphite-agent 0.6.0-3 were built in an Arch chroot and published to the **testing**
channel only; they have not been installed or booted anywhere yet.
