# End-to-end install + snapshot rollback smoke test

`tools/e2e-install-rollback-test.sh` installs a GraphiteOS ISO into a virtual disk in headless
UEFI QEMU, boots the installed system, checks it, then breaks it on purpose and rolls it back
with `graphite rollback`. One command, repeatable, with a PASS/FAIL summary and an optional
JSON report.

It complements `tests/qemu-install.py` (the full release harness with the multi-boot self-test):
this tool is the short "does a fresh ISO install, boot healthy, and roll back?" gate.

## Requirements (host)

- `qemu-system-x86_64`, `qemu-img`, `python3` (standard library only)
- OVMF firmware: `/usr/share/OVMF/OVMF_CODE_4M.fd` and `/usr/share/OVMF/OVMF_VARS_4M.fd`
  (override with `GRAPHITE_OVMF_CODE` / `GRAPHITE_OVMF_VARS`)
- No `7z`/xorriso needed: the kernel and initramfs are read from the ISO with a small built-in
  ISO 9660 reader.
- Disk: a sparse 24 GB qcow2 (grows only as the guest writes). Allow about 15 GB free.
- Time: the install runs under TCG (no KVM needed) and can take a while; each phase has a timeout.

## Run it on a freshly built ISO

```sh
tools/e2e-install-rollback-test.sh --iso out/graphite-2026.12.21-x86_64.iso --dry-run
tools/e2e-install-rollback-test.sh --iso out/graphite-2026.12.21-x86_64.iso \
    --work-dir /workspace/e2e-run --keep-work --json-report /workspace/e2e-run/report.json
```

| Option | Default | Meaning |
|---|---|---|
| `--iso PATH` | required | GraphiteOS ISO to test |
| `--work-dir DIR` | temporary dir | disk, firmware vars, guest scripts, serial logs |
| `--disk-size GB` | `24` | sparse qcow2 size (minimum 12) |
| `--ram MB` | `4096` | guest RAM |
| `--cpus N` | `4` | guest CPUs |
| `--install-method M` | `image` | `image` (offline image copy) or `network` (`--network-install`, pacstrap) |
| `--timeout SEC` | `5400` install / `1800` per boot | per-phase timeout |
| `--keep-work` | off | keep the work dir after success (it is always kept on failure or with `--work-dir`) |
| `--dry-run` | off | validate ISO, host tools and generated guest scripts (`bash -n`), print the plan, no QEMU |
| `--json-report PATH` | none | write the JSON report |

Exit status: `0` PASS (or dry run OK), `1` FAIL, `2` usage error or missing prerequisite.

## Phases

1. **Autoinstall.** Boots the ISO's kernel directly under UEFI with
   `graphite.autorun=http://10.0.2.2:PORT/phase1.sh`. The live ISO's `graphite-autorun` service
   downloads and runs that script as root. It waits for the live keyring, then runs
   `graphite-iso-install --disk /dev/vda --user tester ... --serial-console --yes`
   (LUKS2 + Btrfs subvolumes + Snapper + GRUB + grub-btrfs), checks the exit code and the
   `GRAPHITE-INSTALL: OK` marker, and powers off.
2. **First boot and verification.** Boots the installed disk only (no ISO). The harness types the
   LUKS passphrase and logs in on the serial console, then runs read-only checks as root:
   - `graphite boot-status` exits 0, reports `boot: installed root` and `health now: ok`
     (`boot-status` has no JSON mode today, so `--json` is passed along and ignored; the text is checked)
   - `graphite diagnose --json` exits 0 and returns an object with `ok`, `severity`, `healthy`, `checks`,
     and severity is not `critical`
   - `graphite-settings-backend displays`, `power`, `updates` each exit 0 and return `{"ok": true, ...}`
   - `snapper -c root list` works, `/etc/grub.d/41_snapshots-btrfs` exists, and `grub.cfg`
     references the grub-btrfs snapshot menu
3. **Snapshot, breakage, rollback.** Boots the disk again. Creates the canary
   `/var/lib/graphite-e2e-canary` = `good`, takes a labelled Snapper snapshot
   (`graphite-e2e pre-snapshot`), changes the canary to `broken` and adds
   `/etc/graphite-e2e-broken`, then runs `graphite rollback N`. `graphite rollback` swaps the root
   subvolume but the running system keeps the old root until reboot, so the script mounts the
   Btrfs top level and checks that the new `@` already holds the restored canary and that the old
   root was kept as `@.before-rollback-*`. It reboots, and on the next boot checks that the
   canary is `good`, the breakage file is gone, the root is writable, `graphite boot-status` is
   healthy, snapshot `N` is still listed and the GRUB snapshot menu is still present. Then it
   powers off.

Each guest check prints `E2E-CHECK: PASS|FAIL <name>` on the serial console. A phase passes only
if it printed its `E2E-PHASEn: DONE` marker and no check failed. If a phase fails, later phases
are `SKIPPED`.

## Output and JSON report

The summary lists each phase as `PASS`, `FAIL`, `SKIPPED`, `NOT RUN` or `DRY-RUN`, and ends with
`RESULT: PASS|FAIL|DRY-RUN`. Serial logs are in `<work-dir>/logs/phase1-install.log`,
`phase2-boot.log`, `phase3a-rollback.log` and `phase3b-after-rollback.log`; guest check lines
start with `E2E-CHECK:` and details with `E2E:`.

`--json-report` writes:

```json
{
  "schema": "graphite-e2e-install-rollback/1",
  "tool": "tools/e2e-install-rollback-test.sh",
  "iso": "/path/to/graphite.iso",
  "install_method": "image",
  "work_dir": "/path/to/work",
  "dry_run": false,
  "started": "2026-12-21T16:00:00-05:00",
  "finished": "2026-12-21T16:40:00-05:00",
  "result": "PASS",
  "phases": [
    {"id": 1, "name": "autoinstall", "status": "PASS", "detail": "2 checks passed",
     "log": "logs/phase1-install.log", "checks": [{"status": "PASS", "name": "..."}]},
    {"id": 2, "name": "first-boot-verification", "status": "PASS", "detail": "...", "log": "...", "checks": []},
    {"id": 3, "name": "snapshot-rollback", "status": "PASS", "detail": "...", "log": "...", "checks": []}
  ]
}
```

- `result` is `PASS` only when all three phases are `PASS`; `DRY-RUN` means nothing was booted.
- A phase `FAIL` with "phase did not finish" means the guest never printed its DONE marker
  (boot failure, login failure, or timeout). Read that phase's serial log.
- Each failed check names what broke, e.g. `graphite boot-status: health now ok`.

## Structural tests

`tests/e2e-install-rollback-check.sh` tests the tool without QEMU: CLI parsing, `--help`,
`--dry-run`, error handling, `bash -n` on the generated phase payloads, the JSON schema, and that
every GraphiteOS command and option the payloads call exists in the repo.

## Status

The harness has been tested structurally and with `--dry-run` (including against the real
`graphite-2026.12.21-x86_64.iso`). Phases 1-3 have not yet been run live in QEMU; the first live
run may need small adjustments to serial timing.
