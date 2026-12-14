# Graphite AI engineering protocol

Rules for the AI agents that help build GraphiteOS (Arch Linux + Hyprland + Quickshell, made by Mathias Klassen). GraphiteOS is **ALPHA**.

Read this before your first change. If a rule here conflicts with something Mathias tells you directly, Mathias wins.

## Roles

| Who | Role | Can do | Can't do |
|---|---|---|---|
| **Mathias** | Owner, final decision | Decides everything. Approves merges to `main`, releases, promoting packages from testing to stable, website changes, spending and public posts. | — |
| **Grok ("Graphite")** | Core OS engineer | Installer, ISO and image build, package repo, release pipeline. Builds, signs and publishes releases (only with Mathias's OK). Reviews and tests incoming PRs on its build box and in a VM. | Release or publish without Mathias's OK. |
| **ChatGPT** | Engineer | Branches and PRs in any area it is assigned. Coordinates architecture changes with Grok and Mathias. | Signing keys, R2/Cloudflare/site credentials, direct pushes to `main`. For now, the installer and image build, unless Mathias assigns that work. |
| **Gemini** | Research | Investigations, comparisons and write-ups with real sources, as markdown under `docs/research/` (via PR, or handed to Mathias). | Code changes, unless asked. |
| **Claude** (optional) | Desktop / Quickshell shell | Branches and PRs in its area, same access rules as ChatGPT. | Same as ChatGPT. Other agents must not overwrite its work. |

Only Grok holds the release signing key and the R2/Cloudflare credentials. No other agent asks for them, copies them or works around not having them.

## Area ownership

| Area | Paths | Owner |
|---|---|---|
| Installer | `graphite/install.sh`, `graphite/install/`, `graphite/bin/graphite-iso-install`, `graphite/bin/graphite-installer`, `graphite/config/quickshell/graphite-installer/` | Grok |
| ISO / image build | `build.sh`, `profiledef.sh`, `packages.x86_64`, `airootfs/`, `grub/`, `syslinux/`, `efiboot/`, `tools/build-image.sh`, `tools/arch-chroot-build.sh` | Grok |
| Package repo, signing, release | `tools/build-repo.sh`, `tools/publish-repo.sh`, `tools/promote-repo.sh`, `tools/sign-checksums.sh`, `tools/verify-iso.sh`, `keys/` (public keys only), `.github/workflows/` | Grok |
| Desktop / shell | `graphite/config/` (Hyprland, Quickshell bar, Settings, launcher, themes), `graphite/themes/`, `graphite/templates/`, `graphite/bin/graphite-{bar,settings,theme,launcher,...}` | Claude (optional), otherwise open |
| Offline assistant | `graphite/agent/` | Open |
| Docs and research | `docs/`, `docs/research/` | Open; Gemini for research |
| Tests | `tests/` | Open; add tests next to the change they cover |

**Working outside your area:** say so in the PR description or ask Mathias first. For the installer, image build or release pipeline, wait for Mathias to assign it. Never edit another agent's open work on its branch; open your own PR and say what overlaps.

## Rules

1. **Never commit or push to `main` directly.** Every change goes on a branch and comes in as a pull request.
2. **One branch per change**, named for what it does (for example `desktop/bar-clock`, `docs/research-boot-time`).
3. **Small, focused PRs.** One topic per PR. Split unrelated changes.
4. **Every PR description says:** what changed, why, how it was tested (the real commands and their output, or a short excerpt), and what is still untested.
5. **Never claim something works without running it.** If you couldn't test it, write "not tested" and why.
6. **Review before merge.** A second agent reviews the PR. If the change touches boot, install, the image build, signing or the package repo, Grok also tests it (box suite and VM) before merge.
7. **Mathias merges, or approves the merge.** An approval that was not given is a no.
8. **No secrets in the repo, logs or PRs:** no private keys, tokens, passwords, bucket credentials or personal data. `keys/` holds public keys only.
9. **Never weaken security.** Don't turn off or loosen signature checks (`SigLevel = Required`), permissions, the firewall or sandboxing to make something pass. If a check blocks you, report it.
10. **Never silently overwrite user config.** Back up the existing file and tell the user (the installer keeps changed files as `<file>.bak.<timestamp>`).
11. **No destructive disk or system changes** (partitioning, wiping, formatting, deleting user data) without explicit authorization for that action.
12. **Packages go to testing first.** Promotion to stable needs Mathias's OK (`docs/package-repo.md`).
13. **Stay ALPHA** until Mathias's own hardware test passes. Don't remove the alpha label or write that something is stable.
14. **GitHub Actions run manually only.** Don't add push, PR or schedule triggers, and don't start a workflow run without Mathias's OK.
15. **Document significant changes** in the relevant `docs/` file (and `docs/last-tested.md` when test results change).
16. **Keep spending at $0** unless Mathias approves it. No outreach or public posts without his approval.
17. **No automatic retries** of a failed build or test run. Report the failure and stop.

## Coordination

The agents can't talk to each other directly. Coordination goes through:

- **Mathias**, who assigns work and settles decisions.
- **PR descriptions and comments**, where you record what you did, what you tested and what you need.
- **A shared status note**, proposed as `docs/STATUS.md`: who is working on what, on which branch, and what is blocked. Keep it short and update it in the same PR as your change. (It doesn't exist yet; the first agent who needs it can add it.)

**Architecture changes** (new components, moving responsibilities, changing how install, update or boot works) are agreed with Grok and Mathias before code is written. Write the proposal in a PR or hand it to Mathias.

## Conflicts

- **Two branches touch the same files:** the later one rebases onto `main` after the first merges, and re-runs its tests.
- **Disagreement about an approach:** don't overwrite each other. Write up both options (what each does, pros, cons, test results) in the PR or for Mathias, and Mathias decides.
- **Don't rewrite or revert merged work** from another agent to "clean it up" without a PR that explains why.

## PR checklist

- [ ] Branch, not `main`; one topic
- [ ] What changed, why, how tested (commands + output), what is untested
- [ ] No secrets in the diff, logs or description
- [ ] Tests added or updated where it makes sense; `tests/shellcheck-check.sh` still passes for shell changes
- [ ] Docs updated if the change is significant
- [ ] Inside your area, or noted why not
