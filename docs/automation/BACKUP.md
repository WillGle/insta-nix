# Scheduled Restic backup (C02)

C02 adds scheduling around the existing `install/data.sh`. It does **not**
replace the script's checks with a separate Restic policy.

Components:

- NixOS module: `modules/system/backup`
- packaged CLI: `insta-nix-data`
- service: `insta-nix-backup.service`
- timer: `insta-nix-backup.timer`

## Disabled by default

- `instaNix.backup.enable = false` by default. No timer or service is installed
  while it is disabled.
- `repository = ""` is a placeholder. **No production repository is enrolled by
  this task.**
- Production stays disabled until:
  - O03 supplies the real NAS or repository address and independent recovery
    credentials
  - O04 stays approved
  - C01 secrets enrollment is approved
- The owner must enable the module after those checks. An agent must not run a
  real backup or `restic init`.
- `hosts/laptop/backup.nix` owns the proposed disabled source list. The shared
  `personal` profile loads the backup module; `hosts/laptop` adds the laptop
  policy.
- `hosts/laptop/base.nix` imports it only so restore tools are available.
  Recovery does not schedule a backup.
- No repository is created automatically. Local repositories must already
  exist. Remote repositories are not initialized. Enrollment is explicit.
- No secret goes into the Nix options, manifest, command line, environment,
  service definition, status, test output, repository, ISO, or artifacts. That
  includes Restic passwords, remote credentials, private keys, tokens, Wi-Fi
  secrets, and password hashes.

## Credentials (C01)

The production service requires:

- `instaNix.secrets.enable = true`
- C01 `sops-install-secrets.service`
- a declared C01 secret

```nix
instaNix.secrets.secrets.restic-password = {
  purpose = "restic-password";
  application = "restic";
  required = true;
  path = config.instaNix.backup.passwordFile;
  owner = "root";
  group = "root";
  mode = "0400";
  # Optional, but recommended:
  # restartUnits = [ "insta-nix-backup.service" ];
};
```

`instaNix.backup.passwordFile` defaults to `/run/secrets/restic-password`. It
must match the C01 path.

The password is never a Nix string. The service sets `RESTIC_PASSWORD_FILE` to
the protected path. It does not set `RESTIC_PASSWORD`,
`RESTIC_PASSWORD_COMMAND`, or an interactive prompt.

`data.sh` clears inherited `RESTIC_PASSWORD` and `RESTIC_PASSWORD_COMMAND`.
Only a non-empty protected file is accepted. Repository URLs with embedded
credentials are rejected.

## Repository safety

`instaNix.backup.repository` accepts:

- an enrolled local repository: an absolute path or `local:/...`
- an approved remote: `sftp:`, `rest:`, `s3:`, `b2:`, `azure:`, `gs:`, `swift:`,
  or `rclone:`

### Local repositories

All local paths are canonicalized. These are rejected:

- root
- the Nix store
- Vault
- bind or alias paths
- symlink aliases
- missing mounts

The repository must not contain a backup source, and a backup source must not
contain the repository.

Local mode also needs an explicit expected identity:

```nix
instaNix.backup.local = {
  mountPoint = "/mnt/backup";             # expected external mount
  device = "/dev/disk/by-id/...";         # expected device identifier
  fsType = "ext4";                        # expected filesystem
};
```

At runtime, the script checks `realpath`, `stat`, `mountpoint`, `findmnt`, and
`lsblk` mount `MAJ:MIN`. It does not trust a pathname alone.

The repository must be on the expected external mount. It cannot be on the root
filesystem, Vault, or a memory-backed `tmpfs`, `ramfs`, or `devtmpfs`. It must
already be mounted.

The test-only `INSTA_NIX_BACKUP_TEST_FIXTURE=1` allows a synthetic
memory-backed fixture. The production service never sets it. It does not relax
root, Vault, missing-mount, canonicalization, or source checks. Release smoke
and the backup runtime tests use synthetic off-root fixtures only.

### Remote repositories

Remote mode needs explicit owner approval and a pinned identity:

```nix
instaNix.backup.remoteApproved = true;
instaNix.backup.repositoryId = "<verified-64-hex-Restic-repository-ID>";
```

`data.sh` runs `restic cat config`. It requires a non-empty repository `id` and
refuses a mismatch or an unavailable remote.

The direct-script equivalents are
`INSTA_NIX_BACKUP_REMOTE_APPROVED=1` and
`INSTA_NIX_BACKUP_REPOSITORY_ID=...`.

Status records the backend as a SHA-256 digest of the non-secret repository
string plus the verified Restic repository ID when available. Raw credentials
are never recorded.

A failed identity check never falls back to initialization or an unpinned
repository.

## What gets backed up

`instaNix.backup.sources` is an attribute set. `$HOME` is never included
implicitly. `/` and `/nix/store` are never accepted.

Each source has:

- an absolute `path`
- `required`
- `description`

Canonicalization uses `realpath`. A missing required source blocks success. A
missing optional source is skipped and listed in `skipped_optional`. No secret
scanner decides that a file is safe. The owner approves every source.

The disabled laptop proposal includes only:

- documents
- project source
- wallpapers
- `/mnt/vault/data`

It does not include all of `$HOME`, `~/.ssh`, `.var/app`, databases, or secrets.

The owner may add approved items explicitly:

- `~/.ssh` backup
- selected Flatpak state
- selected mutable config
- other `/mnt/vault/data` entries

C03 handles application-consistent databases. C02 does not claim SQLite safety.

Vault source paths need a mounted Vault. When `vaultDevice` is set, the script
checks it against the actual `findmnt` and `lsblk` mount identity. A symlink or
bind alias cannot bypass the Vault checks.

Default exclusions can be turned off with `useDefaultExcludes = false`. That is
an explicit choice.

Additional `excludes` are passed as Restic `--exclude` patterns. By default, the
script excludes:

- caches
- the Nix store
- build outputs
- downloads
- LLM model roots and files, including GGUF and Safetensors where supported

It does not exclude hidden data indiscriminately, and it does not exclude all
secrets. The generated manifest records these non-secret choices.

## Schedule and retries

- `schedule = "daily"` (`systemd.OnCalendar`). This is a proposed schedule, not
  an active production schedule.
- `Persistent = true`, so a missed run can start after boot.
- No `Condition` turns a missing prerequisite into a successful skip.
- `FixedRandomDelay = true`.
- `RandomizedDelaySec` defaults to 3600 seconds and is capped at 21600.
- `AccuracySec = 1m`.
- The service is oneshot. There is no `Restart`.
- Runs cannot overlap. Backup and check share a `flock -n` lock on
  `instaNix.backup.lockPath`, and the service is oneshot.
- Retries are bounded:
  - `retryAttempts` defaults to 3 and is capped at 10.
  - `retryDelaySec` defaults to 30 and is capped at 3600.
  - Local backup gets one attempt. Remote backup gets bounded retries.
- The shell uses `set -euo pipefail`. It never runs `restic init` and never
  prompts.
- Low priority: `Nice=19`, `IOSchedulingClass=idle`,
  `IOSchedulingPriority=7`.
- The service runs with least privilege and no new privileges.
- Success and failure are recorded as structured JSON. Status does not need raw
  Restic output, and the module produces no credential-bearing logs.

## Status file

`instaNix.backup.statusPath` defaults to
`/var/lib/insta-nix/backup/status.json`. The atomic schema-1 status includes:

- `schema`
- `result`
- `last_success`
- `last_success_snapshot`
- `snapshot_id`
- `last_attempt`
- `started_at`
- `backend`
- `sources`
- `skipped_optional`
- `tags`
- `attempts`

`last_success` is a top-level ISO-8601 UTC timestamp. `last_success` and
`last_success_snapshot` advance only on success.

A failed run keeps the previous success values and sets `result = "failure"`.
It does not refresh the stale timestamp.

The doctor reports an absent status as optional `unknown`. A malformed status,
missing timestamp, or stale status is a required failure. See
[`DOCTOR.md`](./DOCTOR.md).

Approved O04 tier-B retention is 7 daily, 4 weekly, and 1 monthly. Weekly
integrity checks and quarterly restore drills belong to C04. C02 does not
schedule forget, prune, production deletion, or retention budget changes.

## CLI and recovery

`install/data.sh` keeps this interface:

```text
data.sh backup [--exclude PATTERN] [--tag TAG] [--status PATH] [--json]
               [--optional-source ABSOLUTE_PATH]... ABSOLUTE_PATH...
data.sh check
data.sh restore SNAPSHOT_ID NEW_STAGING_DIRECTORY
```

Backup sources are explicit. `--status` overrides `INSTA_NIX_BACKUP_STATUS`.
`--json` or `INSTA_NIX_BACKUP_JSON=1` emits structured JSON.

`check` runs `restic check --read-data` with the same repository checks.

Restore always goes into a **new** directory. It uses `mkdir`, never overwrites
live data, uses an explicit snapshot ID, runs `restic restore --verify`, sets
restrictive permissions, and never restores automatically.

Recovery includes `insta-nix-data`, `restic`, and core tools. Protected
repositories still need the production C01 secrets.

Useful non-secret environment controls:

- `RESTIC_REPOSITORY`
- `RESTIC_PASSWORD_FILE`
- `RESTIC_CACHE_DIR`
- `INSTA_NIX_BACKUP_*`: status, lock, retries, expected mount/device/fstype,
  remote approval and repository ID, test fixture
- `INSTA_NIX_VAULT_*`

Never put secret values in shell arguments, options, or logs.

## Validation (synthetic only)

```bash
nix build --no-link --no-update-lock-file --no-write-lock-file \
  .#checks.x86_64-linux.backup .#checks.x86_64-linux.backup-runtime
nix build --no-link --no-update-lock-file --no-write-lock-file \
  .#checks.x86_64-linux.shellcheck .#checks.x86_64-linux.formatting
./scripts/validate.sh
```

Runtime checks use fake `restic`, `mount`, and block commands, plus synthetic
data and a synthetic password. They cover:

- wrong or missing Vault identity
- wrong mount
- root, Vault, tmpfs, and symlink destinations
- missing required and optional sources
- source canonicalization
- remote approval, unavailable remote, and identity mismatch
- embedded credential rejection
- retries and overlap
- failed and successful status
- last-success preservation
- stale status

Stale and malformed doctor behavior is in `tests/shell/doctor.bats`.

`scripts/release-smoke.sh` uses an explicit test-only tmpfs fixture, a temporary
lock, explicit `restic init`, and a restore comparison. That is not production
policy.

Validation does not run a real backup, enrollment, or restore.
