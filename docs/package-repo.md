# Nessalk package repo ([nessalk])

Nessalk's own code ships as pacman packages (`nessalk-config`, meta-packages
`nessalk-desktop/-gaming/-dev/-nvidia`) in the `[nessalk]` repo. It is listed
**after** the official Arch repos, so it can never replace an Arch package.
Updates arrive through `nessalk update` (pacman); there is no other update channel.

## Signing
`tools/build-repo.sh` signs when `NESSALK_SIGN_KEY` is set:
- every package gets a detached `.sig`
- the database is signed (`repo-add --sign --verify`)
- the public key is exported as `nessalk.pub`, its fingerprint as `nessalk.fpr`

`build.sh` then builds the ISO with `SigLevel = Required` for `[nessalk]`, and the
installer imports `nessalk.pub` into the new system's pacman keyring, locally signs
exactly that key, and sets `SigLevel = Required`.

**Unsigned repos are refused by default.** `nessalk-iso-install` and `install.sh` (preflight) only
accept a local `[nessalk]` repo without `nessalk.pub` + `nessalk.fpr` as an explicit developer
exception: the marker file `nessalk.unsigned` (written by `tools/build-repo.sh` for unsigned TEST
BUILDS) or `NESSALK_ALLOW_UNSIGNED_REPO=1` in the environment. Then the repo gets
`SigLevel = Optional TrustAll`, the installer prints a warning, the installed `/etc/pacman.conf` carries a
`# DEV BUILD` comment above `[nessalk]`, and `nessalk doctor` fails its signature check.
`tools/publish-repo.sh` refuses a repo with the marker. Official Arch repos always use the global
`SigLevel = Required DatabaseOptional`. Test: `tests/siglevel-check.sh`.

```sh
# one-time: a dedicated signing key (keep it offline, never commit it)
export GNUPGHOME=$HOME/nessalk-signing
gpg --quick-gen-key "Nessalk Repo <repo@nessalkos.org>" ed25519 sign 2y
NESSALK_SIGN_KEY=<fingerprint> ./build.sh --container
```
Test: `tests/repo-sign-check.sh` (throwaway key; checks reproducible packages, signed db,
Required SigLevel accepted, tampered package rejected).

## Remote repo (base-3)
Signed builds can point installed systems at a remote copy of the repo, so Nessalk
updates arrive without a new ISO:

```sh
NESSALK_SIGN_KEY=<fingerprint> NESSALK_REPO_URL='https://download.nessalkos.org/repo/$arch' ./build.sh --container
tools/publish-repo.sh out/nessalk-repo          # dry run: verifies signatures, lists changes
tools/publish-repo.sh out/nessalk-repo --yes    # upload to R2 (static files)
```

- The URL is baked into the ISO as `nessalk.url`. The installer lists it first and keeps the
  on-disk copy (`file:///var/lib/nessalk/repo`) as a fallback. pacman uses the first server that
  answers, and every file must carry a valid signature from a trusted key (`SigLevel = Required`).
- Hosting is static files (db, packages, `.sig`). There is no server-side code, and it costs $0 on
  the existing Cloudflare setup. `publish-repo.sh` uploads packages first and the database last,
  so a client never sees a db that names missing files. It reads R2 credentials from the
  environment and never prints them.
- `nessalk-keyring` (built only for signed repos) ships the trusted keys in
  `/usr/share/pacman/keyrings/nessalk*`. Its install hook runs `pacman-key --populate nessalk`.
  `nessalk update` refreshes it before the main `-Syu`, so a rotated key is trusted before
  packages signed with it arrive. Rotation and revocation: docs/key-rotation.md.
- `nessalk repo` shows the servers, signature policy, keyring version and trusted keys.
- Live: releases are signed with the real repo key and published to R2, served at
  `https://download.nessalkos.org/repo/x86_64/`. Release ISOs bake that URL in; a build that leaves
  `NESSALK_REPO_URL` empty has no remote repo. The private key stays offline (docs/key-rotation.md).

## Channels: testing and stable
One bucket, two static paths. Default users only ever see **stable**:

| Channel | R2 path | URL |
|---|---|---|
| stable (default) | `repo/x86_64` | `https://download.nessalkos.org/repo/x86_64/` |
| testing | `repo/testing/x86_64` | `https://download.nessalkos.org/repo/testing/x86_64/` |

```sh
tools/publish-repo.sh out/nessalk-repo --channel testing          # dry run
tools/publish-repo.sh out/nessalk-repo --channel testing --yes    # upload to testing
# ...test it (docs/updates.md), then promote the same signed files to stable:
tools/promote-repo.sh                                              # dry run
tools/promote-repo.sh --yes
```
- Promote copies the testing files to stable unchanged (no rebuild, no re-signing). It verifies every
  signature before uploading, uploads packages first and the database last, and refuses when testing is
  signed with a different key than stable (a key rotation, docs/key-rotation.md; `--allow-key-change`).
- `tools/publish-repo.sh` with no `--channel` still publishes to stable, as before.
- Nothing points at testing by default. To try it on a test machine, add one line **above** the
  existing stable `Server =` line in the `[nessalk]` section of `/etc/pacman.conf`:
  `Server = https://download.nessalkos.org/repo/testing/$arch`. Same key, same `SigLevel = Required`.
  Remove the line to return to stable. There is no `nessalk update --testing` switch (yet).
- Both paths are static files on the existing bucket: $0. Whether the custom domain serves the
  `repo/testing/` prefix is checked on the first real testing publish (the domain serves the bucket).
- Box test, no R2 and no VM: `tests/publish-check.sh` (a local directory stands in for the bucket via
  `NESSALK_PUBLISH_ROOT`).

Test: the QEMU harness signs with a throwaway key and serves the repo over HTTP as the
"remote". After install it swaps in a rebuilt repo with every `pkgrel` bumped
(`NESSALK_PKGREL_BUMP`), and the selftest checks that `nessalk update` upgrades
nessalk-config from it.
