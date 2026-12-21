# Encrypted backups

GraphiteOS includes encrypted, deduplicated backups built on [restic](https://restic.net)
(Arch `extra` package `restic`). Files are encrypted and authenticated on your computer before
anything is written to the destination, so a USB drive, NAS or cloud bucket only ever holds
ciphertext. Use them from **Settings > Backups** (Super+I) or from the command line
(`graphite backup …`, same as `graphite-backup …`).

## Destinations

| Type | `--target` | Notes |
|---|---|---|
| `local` | `/run/media/<you>/<USB>/graphite-backup` | USB drive, external disk or any local folder. The folder must exist and be writable. If it is on the same disk as `/`, `configure` warns and backups refuse to run unless you pass `--allow-same-filesystem` (a disk failure would lose both copies). |
| `sftp` | `sftp:user@host:/path` or `sftp:user@host:port:/path` | A NAS or server over SSH. Uses your SSH keys / agent (`~/.ssh`); password login is not stored. |
| `s3` | `s3:https://<account>.r2.cloudflarestorage.com/<bucket>[/path]` | Any S3-compatible storage, including Cloudflare R2. Credentials never go in the URL. |

## Files

| File | Mode | Contents |
|---|---|---|
| `~/.config/graphite/backup.json` | `0600` | Destination type and URI, folders, extra excludes, retention |
| `~/.config/graphite/backup.env` | `0600` | `RESTIC_PASSWORD`, and for S3/R2 `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` |
| `~/.local/state/graphite/backup-last.json` | `0600` | Time, result and snapshot id of the last backup; last verify |

Secrets are only read from a file (`--password-file`) or stdin (`--password-stdin`,
`--s3-key-id-stdin`, `--s3-secret-stdin`; S3 keys can also come from the environment). They are
never accepted as command-line arguments, never printed, logged or returned in JSON, and are
handed to restic only through its environment. Status output shows a masked destination
(`sftp:a***@nas.local:/backups`, `s3:https://…r2.cloudflarestorage.com/bu***`).

**Keep the encryption password somewhere safe.** Without it the backups cannot be restored, and
Graphite cannot recover it for you.

## Command line

```sh
# USB drive
printf '%s\n' 'correct horse battery staple' | graphite backup configure --type local \
    --target /run/media/$USER/USB/graphite-backup --password-stdin

# NAS over SFTP
graphite backup configure --type sftp --target sftp:me@nas.local:/volume1/graphite --password-file /path/to/pw

# Cloudflare R2 (keys from the environment)
AWS_ACCESS_KEY_ID=... AWS_SECRET_ACCESS_KEY=... graphite backup configure --type s3 \
    --target s3:https://<account>.r2.cloudflarestorage.com/my-bucket --password-stdin < /path/to/pw

graphite backup init                 # create the encrypted repository (once)
graphite backup run                  # back up, then apply retention
graphite backup run --dry-run        # show what would happen; writes nothing
graphite backup status [--json]
graphite backup snapshots [--json]
graphite backup restore --snapshot latest --target ~/Restored-backup-20261221
graphite backup verify               # restic check --read-data-subset=5%
graphite backup schedule enable|disable|status
```

Options for `configure`: `--include DIR` (repeatable, default your home folder),
`--exclude PATTERN` (repeatable), `--keep-daily 7 --keep-weekly 4 --keep-monthly 6`,
`--allow-same-filesystem`.

Every input is validated: values starting with `-`, `.`/`..` path components, spaces and shell
characters, malformed SFTP/S3 URIs, snapshot ids that are not `latest` or hex, and retention counts
that are not positive whole numbers are rejected. Commands are run as argument lists, never
through a shell.

### What is backed up

Your home folder by default. These are always skipped: `.cache`, `node_modules`,
`.local/share/Trash`, `.local/share/Steam/steamapps`, `*.tmp`, `target`, `build` (plus any
`--exclude` you add). After each backup, retention keeps the last 7 daily, 4 weekly and
6 monthly snapshots (`restic forget --prune`).

### Restoring

`restore` writes the snapshot into the folder you give (`--target`), keeping the original paths
inside it, so restoring snapshot `abcd1234` to `~/Restored-backup-20261221` puts your files under
`~/Restored-backup-20261221/home/<you>/`. It refuses `/`, `/home`, your home folder itself and
other system folders, so a restore never overwrites your current files.

## Daily schedule

`graphite-backup.timer` (systemd user timer) runs `graphite-backup.service` once a day
(`OnCalendar=daily`, `Persistent=true` so a missed run happens after the next login,
`RandomizedDelaySec=15m`, low CPU/IO priority). It is **off until you turn it on** in
Settings > Backups or with `graphite backup schedule enable`. The service only runs when
`~/.config/graphite/backup.json` exists. Units live in `/usr/lib/systemd/user/`.

## Settings > Backups

The Backups tab shows a status pill, the destination type and masked destination, the last backup
time and result, and a daily schedule switch. **Back Up Now**, **Verify Integrity**,
**Configure Target** (Local USB / disk, NAS (SFTP), S3 / Cloudflare R2; password and key fields are
masked and sent to the backend over stdin) and the **Snapshots** list with a restore folder and
preview. The window calls `graphite-settings-backend backups …`, which calls `graphite-backup`.

## Limits

- Backups cover files, not the system itself; system rollback stays with Snapper snapshots
  (Settings > Updates & Snapshots).
- SFTP uses key-based SSH authentication.
- The repository password cannot be changed from the UI yet (`restic key` can do it).
