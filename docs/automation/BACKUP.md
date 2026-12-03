# Scheduled Restic backup (C02)

C02 wraps the existing `install/data.sh`; it does **not** replace its checks
with a separate NixOS Restic policy. The NixOS module is
`modules/system/backup`, the packaged CLI is `insta-nix-data`, and the unit is
`insta-nix-backup.service` with `insta-nix-backup.timer`.

## Safe defaults and production gate

- `instaNix.backup.enable = false` by default. No backup timer or service is
  installed while disabled.
- `repository = ""` is a disabled placeholder. **No production repository is
  enrolled by this task.** Production remains disabled until O03 supplies the
  real NAS/repository address and independent recovery credentials, O04 remains
  approved, and C01 secrets enrollment is approved. The owner must explicitly
  enable the module after those checks; an agent must not run a real backup or
  `restic init`.
- `profiles/workstation.nix` imports the module with a proposed, disabled
  source allowlist. `profiles/recovery.nix` imports it only to keep restore
  tools available; recovery does not schedule a backup.
- No repository is automatically created. Local repositories must already
  exist. Remote repositories are not initialized. Explicit enrollment is
  required.
- Nothing in the Nix options, generated manifest, command line, environment,
  service definition, status, test output, repository, ISO, or artifacts contains
  a Restic password, remote credential, private key, token, Wi-Fi secret, or
  password hash.

## C01 credential enrollment

The production service requires `instaNix.secrets.enable = true`, C01
`sops-install-secrets.service`, and a declared C01 secret with:

```nix
instaNix.secrets.secrets.restic-password = {
  purpose = "restic-password";
  application = "restic";
  required = true;
  path = config.instaNix.backup.passwordFile;
  owner = "root";
  group = "root";
  mode = "0400";
  # Optional, but recommended: restartUnits = [ "insta-nix-backup.service" ];
};
```

`instaNix.backup.passwordFile` defaults to `/run/secrets/restic-password` and
must match the C01 path. The password value is never a Nix string. The service
sets `RESTIC_PASSWORD_FILE` to this protected path and does not set
`RESTIC_PASSWORD`, `RESTIC_PASSWORD_COMMAND`, or an interactive prompt.
`data.sh` clears inherited `RESTIC_PASSWORD` and `RESTIC_PASSWORD_COMMAND`.
Only a non-empty protected file is accepted. Credential-bearing repository
URLs are rejected.

## Repository safety and mount identity

`instaNix.backup.repository` accepts an already-enrolled local repository
(absolute path or `local:/...`) or an approved Restic remote repository
(`sftp:`, `rest:`, `s3:`, `b2:`, `azure:`, `gs:`, `swift:`, `rclone:`).

### Local repositories

All local target paths are canonicalized. Root, Nix store, Vault, bind/alias,
symlink aliases, and missing mounts are not accepted. The repository must not
contain a backup source or vice versa. In addition to `repository`, local mode
requires explicit expected identity:

```nix
instaNix.backup.local = {
  mountPoint = "/mnt/backup";             # expected external mount
  device = "/dev/disk/by-id/...";         # expected device identifier
  fsType = "ext4";                        # expected filesystem
};
```

The runtime checks `realpath`, `stat`, `mountpoint`, `findmnt`, and `lsblk`
mount `MAJ:MIN`, not just a pathname. The repository must be on the expected
external mount, not the root filesystem, not Vault, and not a memory-backed
`tmpfs`/`ramfs`/`devtmpfs`. It must already be mounted. The test-only
`INSTA_NIX_BACKUP_TEST_FIXTURE=1` allows a synthetic memory-backed fixture;
it is never set by the NixOS production service and does not relax root,
Vault, missing-mount, canonicalization, or source checks. Release smoke and
the backup runtime tests use synthetic off-root fixtures only.

### Remote repositories

Remote mode requires explicit owner approval and pinned identity:

```nix
instaNix.backup.remoteApproved = true;
instaNix.backup.repositoryId = "<verified-64-hex-Restic-repository-ID>";
```

`data.sh` runs `restic cat config`, requires a non-empty repository `id`, and
refuses a mismatch or unavailable remote. `INSTA_NIX_BACKUP_REMOTE_APPROVED=1`
and `INSTA_NIX_BACKUP_REPOSITORY_ID=...` are the direct-script equivalents.
Backend identity recorded in status is a SHA-256 digest of the non-secret
repository string plus the verified Restic repository ID when available; raw
credentials are not recorded. A failed identity check never falls back to
initialization or an unpinned repository.

## Explicit source allowlist

`instaNix.backup.sources` is an attribute set; `$HOME` is never implicitly
included and `/` or `/nix/store` is never accepted. Every source has an
absolute `path`, `required`, and `description`. Canonicalization uses
`realpath`. A missing required source blocks success; a missing optional source
is omitted and listed in `skipped_optional`. No secret scanner infers that a
file is safe—the owner must approve every source.

The disabled workstation proposal includes only documents, project source,
wallpapers, and `/mnt/vault/data`, not all of `$HOME`, `~/.ssh`, `.var/app`,
databases, or secrets. Owner-approved `~/.ssh` backup, selected Flatpak state,
selected mutable configuration, or other `/mnt/vault/data` entries may be
added explicitly. C03 covers application-consistent databases; C02 does not
claim SQLite safety. Vault source paths require a mounted Vault and, when
configured, `vaultDevice`, checked against actual `findmnt`/`lsblk` mount
identity. A symlink or bind alias cannot bypass Vault checks.

Default exclusions can be disabled with `useDefaultExcludes = false`; doing so
is explicit. Additional `excludes` are passed as Restic `--exclude` patterns.
By default exclude caches, Nix store, build outputs, downloads, and LLM model
roots/files (including GGUF/Safetensors where supported), not hidden data
indiscriminately and not all secrets. The generated manifest records these
non-secret choices.

## Schedule, overlap, retries, and priorities

- `schedule = "daily"` (`systemd.OnCalendar`); this is the proposed C02
  schedule, not an activated production schedule.
- `Persistent = true`, so a missed run can run after boot; no `Condition`
  silently turns a missing prerequisite into a successful skip.
- `FixedRandomDelay = true`, bounded `RandomizedDelaySec` (default 3600 s;
  maximum 21600 s), `AccuracySec = 1m`.
- oneshot service, no `Restart`, no overlapping runs: `flock -n` on
  `instaNix.backup.lockPath` plus systemd oneshot semantics. The same lock is
  used by backup and check.
- bounded retry with `retryAttempts` (default 3, max 10) and `retryDelaySec`
  (default 30 s, max 3600 s); local restic backup has one attempt, remote has
  bounded retries. Shell `set -euo pipefail`, no `restic init`, no prompt.
- low priority `Nice=19`, `IOSchedulingClass=idle`, `IOSchedulingPriority=7`.
- `Type=oneshot`, least-privilege service settings, and no new privileges.
- structured JSON success/failure. No restic raw output is needed for status;
  no credential-bearing logs are produced by this module.

## Status contract and retention

Default `instaNix.backup.statusPath` is
`/var/lib/insta-nix/backup/status.json`. Atomic schema-1 status includes
`schema`, `result`, `last_success`, `last_success_snapshot`, `snapshot_id`,
`last_attempt`, `started_at`, `backend`, `sources`, `skipped_optional`, `tags`,
and `attempts`. **`last_success` is top-level ISO-8601 UTC.** `last_success`
and `last_success_snapshot` advance only on success. A failed run preserves
the previous successful timestamp/snapshot and records `result = "failure"`;
a stale previous timestamp is not refreshed. Doctor reports absent status as
optional unknown, malformed/no-timestamp/stale status as required failure.
See `docs/automation/DOCTOR.md`.

Approved O04 tier-B retention is recorded as 7 daily / 4 weekly / 1 monthly;
weekly integrity checking and quarterly restore drills belong to C04. C02 does
not schedule forget/prune, production deletion, or retention budget changes.

## Existing CLI and recovery

`install/data.sh` preserves:

```text
data.sh backup [--exclude PATTERN] [--tag TAG] [--status PATH] [--json]
               [--optional-source ABSOLUTE_PATH]... ABSOLUTE_PATH...
data.sh check
data.sh restore SNAPSHOT_ID NEW_STAGING_DIRECTORY
```

Backup sources are explicit. `--status` overrides `INSTA_NIX_BACKUP_STATUS`.
`--json` or `INSTA_NIX_BACKUP_JSON=1` emits structured JSON. `check` uses
`restic check --read-data` with the same repository checks. Restore is always
staged into a **new** directory (`mkdir`, no live overwrite), uses explicit
snapshot IDs, `restic restore --verify`, restrictive permissions, and no
automatic restore. Recovery includes `insta-nix-data`, `restic`, and core
tools; production C01 secrets are still required for protected repositories.

Useful non-secret environment controls are `RESTIC_REPOSITORY`,
`RESTIC_PASSWORD_FILE`, `RESTIC_CACHE_DIR`, `INSTA_NIX_BACKUP_*` (status,
lock, retries, expected mount/device/fstype, remote approval/repository ID,
test fixture), and `INSTA_NIX_VAULT_*`. Never put secret values in shell
argv, options, or logs.

## Validation (synthetic only)

```bash
nix build --no-link --no-update-lock-file --no-write-lock-file \
  .#checks.x86_64-linux.backup .#checks.x86_64-linux.backup-runtime
nix build --no-link --no-update-lock-file --no-write-lock-file \
  .#checks.x86_64-linux.shellcheck .#checks.x86_64-linux.formatting
./scripts/validate.sh
```

Runtime checks use fake restic/mount/block commands, synthetic data, and a
synthetic password, covering wrong/missing Vault identity, wrong mount,
root/Vault/tmpfs/symlink destinations, missing required and optional sources,
source canonicalization, remote approval/unavailable/identity, embedded
credential rejection, retries, overlap, failed/successful status,
last-success preservation, and stale status. Stale/malformed doctor behavior
is in `tests/shell/doctor.bats`. Existing `scripts/release-smoke.sh` uses an
explicit test-only tmpfs fixture, temporary lock, explicit `restic init`, and
restore comparison; that is not production policy. No real backup, enrollment,
or restore is run by validation.
