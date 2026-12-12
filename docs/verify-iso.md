# Verifying a Graphite ISO

A checksum alone only tells you the download was not corrupted: whoever can replace the ISO can
replace the checksum next to it. The release checksum file is therefore **signed** with the Graphite
release key. Check three things: the key, the signature, the ISO.

**Release key fingerprint**

```
ABF3 C3CE 7BF9 1BD3 3A68  DF00 B636 FD2E E2B1 C39E
```

This is the same key that signs the `[graphite]` package repo (docs/package-repo.md). Compare the
fingerprint with a second place you trust (this repository over HTTPS and the Graphite website) before
relying on a key file you downloaded.

## What you need
- the ISO, e.g. `graphite-2026.12.01-x86_64.iso`
- its checksum file `graphite-2026.12.01-x86_64.iso.sha256` and the signature `graphite-2026.12.01-x86_64.iso.sha256.asc`
- the public key file `graphite.pub` (published next to the ISO)
- `gpg` and `sha256sum` (Linux and macOS have them; on Windows use WSL or Gpg4win)

## Easy way (Linux/macOS, from a checkout of this repo)
```sh
tools/verify-iso.sh --key graphite.pub graphite-2026.12.01-x86_64.iso.sha256 graphite-2026.12.01-x86_64.iso
```
It prints `ok` for each step and `VERIFIED` at the end. Any `FAIL` line means: do not use that ISO.

## By hand
```sh
gpg --show-keys --with-fingerprint graphite.pub          # the fingerprint above must be listed
gpg --import graphite.pub
gpg --verify graphite-2026.12.01-x86_64.iso.sha256.asc graphite-2026.12.01-x86_64.iso.sha256
#   expect: Good signature ... and the primary key fingerprint above
sha256sum -c graphite-2026.12.01-x86_64.iso.sha256       # expect: graphite-...iso: OK
```
`gpg` may add "This key is not certified with a trusted signature". That is normal for a key you have
not personally signed; the fingerprint comparison is the check that matters.

## CI builds
The manual GitHub Actions build (`.github/workflows/build-iso.yml`) is **unsigned**: the signing key
never goes to GitHub. Its `SHA256SUMS` is an integrity record for comparing against a local build
(docs/reproducible-builds.md). A maintainer can sign a CI `SHA256SUMS` locally:

```sh
GRAPHITE_SIGN_KEY=ABF3C3CE7BF91BD33A68DF00B636FD2EE2B1C39E tools/sign-checksums.sh SHA256SUMS
```

## For the maintainer
`GRAPHITE_SIGN_KEY=<fingerprint> ./build.sh --container` (the same flag that signs the packages)
also writes `out/<iso>.sha256.asc` and copies `graphite.pub` to `out/`. Publish the `.iso`, `.sha256`,
`.sha256.asc` and `graphite.pub` together. `tests/iso-sign-check.sh` covers signing and verification
with a throwaway key (no VM, no real key).

## Building a release
`./build.sh --release` refuses to run unless `GRAPHITE_SIGN_KEY` is set (signed packages, signed
`<iso>.sha256.asc`) and the package snapshot is pinned (`GRAPHITE_SNAPSHOT` not `live`). A build without
`--release` is a test build and says so; test ISOs are for the VM harness, never for publishing.
