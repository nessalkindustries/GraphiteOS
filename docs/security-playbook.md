# Security-fix playbook

Arch has no security-only channel: a fix reaches Graphite users as a normal update from the live Arch
mirrors, on their next `graphite update` (a full `pacman -Syu`). Graphite does not delay Arch packages
(docs/updates.md). This playbook is about noticing, checking, and speeding up what is ours.

## Rules
- **Mathias approves any emergency publish to stable and any public note** (website, social, announcement).
  Nobody else, and no automation, publishes or posts.
- Never print or log the signing key or R2 secrets. Signing stays offline (docs/key-rotation.md).
- No retries of a failed test run without Mathias's OK.

## Noticing
- `graphite update` already shows Arch news since the last update; read it first.
- Watch for urgent upstream fixes in what Graphite depends on most: `linux`, `glibc`, `openssl`, `sudo`,
  `pacman`, `grub`, `systemd`, Hyprland and its stack, and our own packages.
- **`arch-audit` is a helper, not proof.** It reads security.archlinux.org, which published almost
  nothing between June 2025 and October 2026, and the ArchWiki still marks the tracker as not reliably
  updated. A clean `arch-audit -u` does not mean the system is safe; `-u` lists installed packages whose fix
  is already in the repos (`-c` adds CVE numbers). Use it to spot what a `graphite update` would fix.

## Fast path: a fix in Arch
1. Confirm the fixed package version is in the Arch repos (`pacman -Si PKG` on a current system).
2. Users are covered by `graphite update`. Nothing to publish.
3. If it touches something risky (kernel, bootloader, `pacman`, `glibc`, the compositor), run a
   `quick --checks update` on the box (with Mathias's OK for the VM run) and record it
   (`tools/record-tested.sh`).
4. If it affects users, **draft** a short note for Mathias (what, who is affected, "run `graphite update`
   then reboot"). He decides whether and where it is posted.

## Fast path: a bug in Graphite's own packages
1. Fix on a branch, PR as usual. Build the repo signed (docs/package-repo.md).
2. Publish to **testing** (`tools/publish-repo.sh --channel testing --yes`), run the promote gate
   (docs/updates.md).
3. With Mathias's OK: `tools/promote-repo.sh --yes`. Verify `https://download.graphiteos.org/repo/x86_64/`
   serves the new database.
4. Draft the note for Mathias. A new ISO is separate and follows the normal desktop-run release gate.

## Compromised or leaked signing key
Follow "Compromised key" in docs/key-rotation.md, with Mathias in the loop at every step.

## Undo
A bad update: `graphite rollback N` (docs/recovery.md). A bad Graphite package already on stable: publish
the previous good build to testing, test, promote it (same steps as a fix).
