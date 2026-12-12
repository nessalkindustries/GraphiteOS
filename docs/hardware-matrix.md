# Hardware testing matrix

Status of GraphiteOS on real hardware. **Everything is unverified until a named test on that hardware
passed**, and the row then cites it. "vm-only" means it passed in the QEMU harness, which says nothing
about real devices. Release stage: **ALPHA** until Mathias's physical PC test passes
(docs/hardware-test-checklist.md).

Statuses: `unverified` (never tested on real hardware), `vm-only` (QEMU harness only),
`verified` (passed on real hardware; Evidence must name the machine, date and log or checklist).
Checked by tests/hw-matrix-check.sh.

| Area | Item | Status | Evidence |
|---|---|---|---|
| Install | UEFI boot of the ISO from USB | unverified | |
| Install | LUKS2 + Btrfs install, first boot, passphrase prompt | vm-only | s18 release run 2026-11-13 (docs/last-tested.md) |
| Install | Installer over real Wi-Fi | unverified | VM uses virtual Ethernet |
| Boot | Snapshot boot from GRUB, rollback round trip | vm-only | s18 release run 2026-11-13 |
| Boot | Secure Boot enrolment (sbctl) | unverified | status/plan only, read-only, in s18 |
| Boot | linux-lts fallback entry boots | unverified | |
| GPU | Intel integrated graphics | unverified | |
| GPU | AMD graphics | unverified | |
| GPU | NVIDIA Turing or newer (nvidia-open, linux + linux-lts) | unverified | box test of the driver choice only (tests/gpu-check.sh) |
| GPU | NVIDIA pre-Turing (stays on nouveau) | unverified | box test of the driver choice only |
| GPU | Hybrid Intel/AMD + NVIDIA laptop | unverified | |
| Display | Multiple monitors | unverified | |
| Display | HiDPI scaling | unverified | |
| Laptop | Suspend and resume | unverified | |
| Laptop | Lid close, battery status, brightness keys | unverified | |
| Network | Wi-Fi chips (Intel, Realtek, MediaTek, Broadcom) | unverified | |
| Network | Bluetooth pairing and audio | unverified | |
| Audio | Built-in speakers, headphones, HDMI audio (PipeWire) | unverified | VM audio smoke only |
| Input | Touchpad gestures, external mouse and keyboard | unverified | |
| Agent | Local model on CPU (graphite-agent) | vm-only | agent smoke in the harness |
| Firmware | fwupd firmware updates | unverified | |

When a row passes on real hardware, change it to `verified` and fill Evidence, for example
"Skeleten80 (Ryzen + RTX 3070), 2026-12-20, hardware-test-checklist run". Never mark a row verified from a
VM run or a box test.
