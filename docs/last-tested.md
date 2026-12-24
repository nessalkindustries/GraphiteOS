# Last tested

Passing runs only, newest last. See docs/updates.md for what each profile covers and what it does not.
"Live Arch" = `nessalk update` (formerly `graphite update`) / `pacman -Syu` ran against the live Arch mirrors that day; the ISO
Historical rows below were tested under the former GraphiteOS name before the rename to NessalkOS.
install itself uses the archive day shown.

| Date | Commit | Profile | Checks | ISO | ISO archive day | Live Arch update tested | Note |
|---|---|---|---|---|---|---|---|
| 2026-11-13 | af42444 | desktop | all | graphite-2026.11.13-x86_64.iso | 2026/11/06 | yes | release run, smoke 120/0; seeded from the release record, not by the script |
| 2026-12-12 | f6cbf21 | quick (QEMU VM) | core,desktop,repo,update,agent,gpu,installer | graphite-2026.12.12-x86_64.iso | 2026/11/06 | no (update ran against the harness test repo, not live Arch mirrors) | VM run 6, milestone 3; selftest 44 ok, smoke 65 ok, 0 failures; virtual GPU only, no physical hardware |

## Not a pass: runs since the last row above (hardening milestone, 2026-12-12)

These did **not** pass. They are listed so nothing above is read as covering them. Nothing here is
a tested release; the failed runs below come before VM run 6 (PASS, in the table above).

| Date | Commit | What ran | Result |
|---|---|---|---|
| 2026-12-12 | 3220c25 + smoke tests | QEMU quick run (`--checks core,desktop,repo,update,agent,gpu,installer`), fresh ISO built from main | Live-ISO installer checks passed (live NetworkManager, offline preflight, failure cleanup, reset). The install itself failed at step 11/12: `umount: /mnt: target is busy`. Nothing after the install ran (no boot, no selftest, no smoke). |
| 2026-12-12 | f340d99 (installer from PR #59 overlaid on the same ISO) | same run | Same failure at step 11/12 after the retries added in #59, so the holder is not a process chrooted in /mnt. PR #60 (open-file holders, lazy-unmount fallback) was written after this run and has **not** been run in a VM. |

Box-only checks (no VM) that ran and passed on the merged code: see the "Box-level checks" list in
tests/README.md (including tests/finish-umount-check.sh, 15 checks). Packages graphite-config
0.3.0-34 and graphite-agent 0.6.0-3 were built in an Arch chroot and published to the **testing**
channel only; they have not been installed or booted anywhere yet.

### Milestone 2 (trust and recovery), 2026-12-12, box-only

PRs #62 (signature enforcement), #63 (doctor sudo/polkit checks), #64 (update preflight: pacman lock,
free space), #65 (failed-update recovery guidance) and this pkgrel bump ran **box tests only**
(tests/siglevel-check.sh, tests/doctor-check.sh, tests/update-preflight-check.sh,
tests/update-recovery-check.sh plus the existing box suite). graphite-config 0.3.0-35 was built in the Arch
chroot and published to the **testing** channel only. No VM run and no physical install has covered any of
it. The VM rerun for the #59/#60 umount fixes did **not** happen: after a box restart the
2026-12-12 test ISO and qemu were no longer on the box (and building a new ISO was out of scope).
Box suite caveats: tests/repo-sync-pair-check.sh needs podman/docker and tests/chroot-build-check.sh's
package-content checks need host zstd; neither is on the box, so those two did not pass for environment
reasons (same result on main before these PRs).

### VM run 4, 2026-12-12: FAIL (hung, stopped; not a pass)

ISO `graphite-2026.12.12-x86_64.iso` rebuilt from main 942ff15 in the Arch chroot (throwaway VM-test signing
key, same as the earlier h2 ISO build), sha256 `35dd569a617115df2c306f86f61583b89a269aa043d17eb23583c9fbbfc1b1e8`,
checksum file signature verifies. Kept in /workspace/h2-iso/isos/. QEMU quick run,
`--overlay-installer --checks core,desktop,repo,update,agent,gpu,installer`. Logs: /workspace/h2-vm/run4.log and
/workspace/h2-vm/harness-run4/ (install.log, boot-1.log, result.txt).

| Part | Result |
|---|---|
| Live-ISO installer checks (NetworkManager, offline preflight, failure cleanup, reset) | PASS |
| Install, including step 11/12 "Finishing" (the umount that failed in runs 1 and 2) | PASS: `GRAPHITE-INSTALL: OK`, no "target is busy" (#59/#60 fixes worked in this VM run) |
| First boot, selftest core + repo checks | 37 ok, 0 FAIL, then the selftest crashed: `graphite-selftest: line 103: pre: unbound variable` |
| update, desktop, agent, gpu smoke | did not run (selftest never reached ALL DONE) |

Cause: PR #57 (8c57c5c) put `remote_update_checks "$pre"` inside `common_checks()`, but `pre` is only set
later, so with `set -u` the selftest exits. The harness then waited for ALL DONE. boot-1.log had no new output
after 08:31:11 and the disk had no writes after 09:18:48, so the run was stopped at 09:39 EST. No retry.
The test script bug is not fixed yet.

### VM run 5, 2026-12-12: FAIL (1 smoke failure; selftest fix from #69 confirmed)

Harness from main 273daa0 (includes the #69 selftest fix). Same ISO as run 4 (rebuilt from 942ff15, sha256
`35dd569a617115df2c306f86f61583b89a269aa043d17eb23583c9fbbfc1b1e8`), harness serves tests/selftest.sh from the
checkout. QEMU quick run, `--overlay-installer --checks core,desktop,repo,update,agent,gpu,installer`.
Logs: /workspace/h2-vm/run5.log and /workspace/h2-vm/harness-run5/.

| Part | Result |
|---|---|
| installer (live checks: NetworkManager, offline preflight, failure cleanup, reset) | PASS |
| Install, including step 11/12 "Finishing" (umount) | PASS: `GRAPHITE-INSTALL: OK` in 2314 s, no "target is busy" |
| core + repo (selftest) | PASS: the #69 fix works; "[graphite] remote server listed first" ok, no unbound variable |
| update | PASS: `graphite update` ok, pulled the newer graphite-config from the remote repo, keyring at the remote version, `pacman -Syu` ok, labelled pre-update snapshot |
| desktop (Hyprland, first boot, bar, terminal, fetch, network, GL, launcher, notifications) | 1 FAIL: "launcher opened on the first try (attempts: 2)". Attempt 1 did not map the launcher (isOpen=false); the retry opened it, and "launcher opens" and "launcher closes" passed. The smoke test retries because a dispatch can be lost under TCG, but still requires the first attempt to succeed. |
| agent | PASS |
| gpu | PASS (virtual GPU; NVIDIA plans checked from fixtures) |
| installer GUI smoke | PASS |
| Overall | `RESULT: FAIL (all-done=True, failures=1)` |

Selftest: 44 ok. Smoke: 64 ok, 1 FAIL. No hang. No retry.

### VM run 6, 2026-12-12: PASS (milestone 3)

ISO `graphite-2026.12.12-x86_64.iso` rebuilt from main f6cbf21 (after the milestone 3 PRs #71-#85) in the Arch
chroot (throwaway VM-test signing key), sha256 `6bd2bc6bc5bdab111c2bb57a267d3597dc6b9bfe24d355f4952fa3ba7928a008`.
Kept in /workspace/h2-iso/isos-final/. QEMU quick run,
`--overlay-installer --checks core,desktop,repo,update,agent,gpu,installer`, 12:20-13:32 EST. One run, no retry.
Logs: /workspace/h2-vm/run6.log and /workspace/h2-vm/harness-run6/ (install.log, boot-1.log, boot-shot.log,
result.txt, screenshots). The VM disk was deleted after the run.

| Part | Result |
|---|---|
| installer (live checks: NetworkManager, offline preflight, failure cleanup, reset) | PASS |
| Install, including step 11/12 "Finishing" (umount) | PASS: `GRAPHITE-INSTALL: OK` in 2263 s, no "target is busy" |
| core + repo (selftest) | PASS |
| update | PASS: `graphite update` ok, pulled graphite-config 0.3.0-36 -> 0.3.0-36.1 from the remote test repo, keyring at the remote version, `pacman -Syu` ok, labelled pre-update snapshot |
| desktop (Hyprland, first boot, bar, terminal, fetch, network, GL, launcher, notifications) | PASS: "launcher opened every time its command ran (attempts: 1, ran-but-not-opened: 0)" (the run 5 launcher failure did not recur) |
| agent | PASS |
| gpu | PASS (virtual GPU; NVIDIA plans checked from fixtures) |
| installer GUI smoke | PASS |
| Overall | `RESULT: PASS (all-done=True, failures=0)` |

Selftest: 44 ok. Smoke: 65 ok. 0 FAIL. No hang.

Note: the harness logged `screenshot convert failed: ... wt-final/out/graphite-installed-desktop.png` because
its output folder `out/` did not exist; the final desktop frame was kept as harness-run6/installed.ppm and
converted afterwards to harness-run6/graphite-installed-desktop.png. This did not affect any check.

Scope: QEMU VM only. Nothing here covers physical hardware (real GPUs, firmware, Wi-Fi). The update ran
against the harness test repo, not the live Arch mirrors, and the packages on the testing channel
were not downloaded from the public testing server in this run: the VM used the harness repo
(http://10.0.2.2:8813) and its repo-next. The installed versions were graphite-config 0.3.0-36.1 and
graphite-agent 0.6.0-4.1 (the ISO build's pkgrel-bumped copies).
