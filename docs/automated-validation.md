# GRAPHITE-E003 — Automated validation

ALPHA. Owner-authorized cross-area proposal; Grok reviews the workflow before merge. No workflow dispatch or merge without Mathias's separate approval.

## Running (only after approval)

Actions > Graphite validation (manual) > Run workflow. Start with source mode. Then quick, 2026.12.14, image-offline; full uses the existing desktop release-profile harness. Dec 12 requires network and may lack the timing marker in its older installer: incomplete evidence is not a pass. No automatic workflow retries, publication, credentials or release changes. Standard hosted Ubuntu runner only, no paid resources authorized. Existing QEMU TCG configuration (4 guest vCPU, 6 GiB RAM); no host physical disk. The source job runs 13 selected suites, stops on first failed suite and records remaining suites as not run; skip messages yield PASS_WITH_SKIPS, not a complete pass.

## Evidence and limits

The exact website-published ISO size and SHA-256 are pinned from graphiteos-site commits 3080751 and 244cc4d. This verifies identity, not independent OpenPGP authenticity. Signing verification remains a separate release gate. VM harness source revision is recorded and may differ from the binary build revision. No overlays, injected packages or private repository. The guest may use public repositories. A VM pass requires harness exit zero, completion marker, matching installer timing method, and for image-offline the existing harness network-disabled evidence. This is not host-enforced network isolation. No physical compatibility certification. Known per-stage timing defect is outside this change.

The disposable hosted runner removes preinstalled tool directories to reclaim storage and requires 30 GiB free before download. If insufficient, stop; do not provision a paid runner. QEMU/OVMF paths, timeouts, package dependencies and real cloud capacity are unverified. Seven-day artifacts contain selected logs/screenshots and summaries, not ISO or guest disk. Review evidence before sharing.

## Local verification

python3 -m unittest discover -s tests/ci -p 'test_*.py' -v: Ran 11 tests, OK (synthetic logs and hash fixture). YAML parsed and manual-only/read-only/no release/secret references assertions passed. Actionlint unavailable. Full source suite, ISO download, boot and cloud jobs not executed. No change to docs/last-tested.md because no OS tests ran.
