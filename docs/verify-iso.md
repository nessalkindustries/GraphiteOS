# Verifying a Nessalk ISO

A checksum alone only tells you the download was not corrupted: whoever can replace the ISO can
replace the checksum next to it. The release checksum file is therefore **signed** with the Nessalk
release key. Check three things: the key, the signature, the ISO.

**Release key fingerprint**

```
ABF3 C3CE 7BF9 1BD3 3A68  DF00 B636 FD2E E2B1 C39E
```

This is the same key that signs the `[nessalk]` package repo (docs/package-repo.md). Compare the
fingerprint with a second place you trust (this repository over HTTPS and the Nessalk website) before
relying on a key file you downloaded.

## What you need
- the ISO, e.g. `nessalk-2026.12.01-x86_64.iso`
- its checksum file `nessalk-2026.12.01-x86_64.iso.sha256` and the signature `nessalk-2026.12.01-x86_64.iso.sha256.asc`
- the public key file `nessalk.pub` (published next to the ISO)
- `gpg` and `sha256sum` (Linux and macOS have them; on Windows use WSL or Gpg4win)

## Easy way (Linux/macOS, from a checkout of this repo)
```sh
tools/verify-iso.sh --key nessalk.pub nessalk-2026.12.01-x86_64.iso.sha256 nessalk-2026.12.01-x86_64.iso
```
It prints `ok` for each step and `VERIFIED` at the end. Any `FAIL` line means: do not use that ISO.

## By hand
```sh
gpg --show-keys --with-fingerprint nessalk.pub          # the fingerprint above must be listed
gpg --import nessalk.pub
gpg --verify nessalk-2026.12.01-x86_64.iso.sha256.asc nessalk-2026.12.01-x86_64.iso.sha256
#   expect: Good signature ... and the primary key fingerprint above
sha256sum -c nessalk-2026.12.01-x86_64.iso.sha256       # expect: nessalk-...iso: OK
```
`gpg` may add "This key is not certified with a trusted signature". That is normal for a key you have
not personally signed; the fingerprint comparison is the check that matters.

## CI builds
The manual GitHub Actions build (`.github/workflows/build-iso.yml`) is **unsigned**: the signing key
never goes to GitHub. Its `SHA256SUMS` is an integrity record for comparing against a local build
(docs/reproducible-builds.md). A maintainer can sign a CI `SHA256SUMS` locally:

```sh
NESSALK_SIGN_KEY=ABF3C3CE7BF91BD33A68DF00B636FD2EE2B1C39E tools/sign-checksums.sh SHA256SUMS
```

## For the maintainer
`NESSALK_SIGN_KEY=<fingerprint> ./build.sh --container` (the same flag that signs the packages)
also writes `out/<iso>.sha256.asc` and copies `nessalk.pub` to `out/`. Publish the `.iso`, `.sha256`,
`.sha256.asc` and `nessalk.pub` together. `tests/iso-sign-check.sh` covers signing and verification
with a throwaway key (no VM, no real key).

## Building a release
`./build.sh --release` refuses to run unless `NESSALK_SIGN_KEY` is set (signed packages, signed
`<iso>.sha256.asc`) and the package snapshot is pinned (`NESSALK_SNAPSHOT` not `live`). A build without
`--release` is a test build and says so; test ISOs are for the VM harness, never for publishing.
