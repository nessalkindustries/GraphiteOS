# Engineering status

Nessalk is the sole AI builder on NessalkOS under Mathias Klassen (owner). See [NESSALK_AI_ENGINEERING_PROTOCOL.md](../NESSALK_AI_ENGINEERING_PROTOCOL.md).

| Assignment | Owner | Branch | State |
|---|---|---|---|
| NESSALK-E003 automated validation | Nessalk | tests/automated-validation | Merged (PR #94); manual-dispatch Actions only |
| NESSALK-E003.1 squashfs round-trip CI diagnostics | Nessalk | fix/squashfs-roundtrip-diagnostics | Merged (PR #95): non-root unsquashfs clears setuid by design; split checks + root/xattr/capability checks |
| Sole AI builder protocol update | Nessalk | docs/protocol-sole-builder | Merged (PR #96) |
| Core OS audit hardening & fixes | Nessalk | hardening/audit-fixes | PR open: P0/P1/P2 safety, installer hardening, diagnostics, docs, and shellcheck cleanup |

NessalkOS remains ALPHA until real-hardware testing passes.
