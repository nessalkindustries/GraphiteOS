# Engineering status

Graphite is the sole AI builder on GraphiteOS under Mathias Klassen (owner). See [GRAPHITE_AI_ENGINEERING_PROTOCOL.md](../GRAPHITE_AI_ENGINEERING_PROTOCOL.md).

| Assignment | Owner | Branch | State |
|---|---|---|---|
| GRAPHITE-E003 automated validation | Graphite | tests/automated-validation | Merged (PR #94); manual-dispatch Actions only |
| GRAPHITE-E003.1 squashfs round-trip CI diagnostics | Graphite | fix/squashfs-roundtrip-diagnostics | Merged (PR #95): non-root unsquashfs clears setuid by design; split checks + root/xattr/capability checks |
| Sole AI builder protocol update | Graphite | docs/protocol-sole-builder | Merged (PR #96) |
| Core OS audit hardening & fixes | Graphite | hardening/audit-fixes | PR open: P0/P1/P2 safety, installer hardening, diagnostics, docs, and shellcheck cleanup |

GraphiteOS remains ALPHA until real-hardware testing passes.
