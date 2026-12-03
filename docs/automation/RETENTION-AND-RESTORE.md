# Retention, integrity checks, and restore drills (C04)

C04 extends `modules/system/backup` and `install/data.sh`.

The project checked Restic **0.18.1** (pinned nixpkgs) `forget`, `prune`,
`check`, `snapshots`, and `restore` behavior with `restic ... --help`.

No production repository is enabled. All tests use temporary synthetic Restic
repositories. Only an explicitly approved test fixture runs real
`restic forget` plus `restic prune`. No agent runs production pruning.

## Schedules

Production remains disabled under C02. When it is independently enrolled, the
same lock and credentials protect separate units:

| Unit | Job |
|---|---|
| `insta-nix-backup` + `insta-nix-backup.timer` | Daily backup plus C03 |
| `insta-nix-backup-check` + `insta-nix-backup-check.timer` | Weekly full integrity check |
| `insta-nix-restore-drill` + `insta-nix-restore-drill.timer` | Monthly staged restore drill |

Settings:

- `checkSchedule="weekly"`
- `restoreDrillSchedule="monthly"`
- `Persistent=true`
- `FixedRandomDelay=true`
- bounded `checkRandomizedDelaySec` and `restoreDrillRandomizedDelaySec`
- `AccuracySec=1m`
- oneshot units with `Restart=no`

Runs cannot overlap:

- shared `flock -n`
- no repository `--no-lock`
- one `restic` operation at a time
- checks use the same C02 lock

`restore-drill` has `After=insta-nix-backup-check.service`, but it does not
require a check that just finished. It reads the recorded status. It never
restores live data.

`goal.md` proposes monthly restore drills. The existing O04 tier-B policy says
weekly integrity plus quarterly restore drills. Choose the owner schedule
before production, without weakening safety. The default here is `monthly`,
which matches C04.

## Full versus sampled checks

`data.sh check` keeps C02 behavior and adds `--read-data` by default. It records
`check_mode=full-read-data` and `full=true`. This reads all repository data, not
just metadata. Weekly scheduling uses this mode.

`data.sh check --read-data-subset N|n/t|N%` uses verified Restic 0.18.1
`--read-data-subset`. It records `check_mode=sampled-read-data` and `full=false`.
It is **never** called full.

A sampled check cannot authorize pruning. It also cannot satisfy the doctor's
`full-read-data` requirement.

Restic `check` itself verifies repository structure. For large repositories, do
periodic sampled checks **and** periodic full `--read-data` checks. Never claim
that sampled coverage is full.

Missing or corrupt data makes the check fail, and no prune runs.

A weekly full check is feasible and safe by default. A large repo may choose
owner-approved sampled weekly checks plus a full monthly check. It still cannot
prune based on sampled-only evidence.

## Status files

Each job has its own status:

| Job | Option | Default status file | Key fields |
|---|---|---|---|
| Backup | `instaNix.backup.statusPath` | `/var/lib/insta-nix/backup/status.json` | `last_success`, `last_success_snapshot` |
| Integrity | `instaNix.backup.checkStatusPath` | `check-status.json` | `last_success`, `check_mode`, `full`, `checked_at`, `last_attempt`, `result`, repository ID |
| Restore | `instaNix.backup.restoreDrillStatusPath` | `restore-drill-status.json` | `last_success`, `last_attempt`, `snapshot_id`, `last_success_snapshot`, `full_restore=true`, `verification`, repository ID |

The integrity job's `last_success_check` is represented by its top-level
`last_success`, separate from the backup job.

Failed checks and restores record `result=failure`. They keep the previous
success values and never advance `last_success`. They do not log raw app or
credential output.

`scripts/doctor.sh` uses the `backup-check` and `restore-drill` checks:

- absent: optional `unknown`
- malformed, failed, or stale: required failure
- `DOCTOR_BACKUP_CHECK_MAX_AGE_HOURS` default: 192
- `DOCTOR_RESTORE_DRILL_MAX_AGE_HOURS` default: 768
- backup freshness stays separate under `DOCTOR_BACKUP_MAX_AGE_HOURS`

No Restic output or credential logs are emitted. The password comes from a C01
protected file.

Never use `RESTIC_PASSWORD`, `RESTIC_PASSWORD_COMMAND`, embedded URL
credentials, a repository URL in status, or a secret-bearing artifact.

Store backup storage credentials and the recovery key separately and
recoverably, not in the backup repository. C01 production enrollment is still
required.

## Restore drills

The CLI keeps C02 `restic restore --verify` behavior and adds:

```text
data.sh restore SNAPSHOT_ID NEW_STAGING_DIRECTORY
data.sh restore-drill SNAPSHOT_ID NEW_STAGING_DIRECTORY [--status PATH] [--json]
```

Rules:

- The snapshot ID must be explicit 8–64 hex characters.
- **`latest` is rejected.**
- No `snapshot:subdir`.
- No `--delete`.
- No automatic restore.
- No live source overwrite.
- `restic snapshots` checks the ID first.
- The target must not exist.
- The script uses `mkdir`, `umask 077`, canonical `realpath`, and no symlink.
- Staging is new and owned by the job.
- Output cannot be inside the repository, Vault, root, or Nix store.
- No `--overwrite` live behavior.
- `restic restore --verify` compares restored content.
- Fixture byte comparison and known synthetic record checks run.
- `restic check` verifies the repository.

The scheduled `insta-nix-restore-drill`:

1. Reads the latest successful backup and successful **full** check.
2. Uses an explicit snapshot ID.
3. Verifies the repository identity.
4. Creates a new `mktemp` staging folder under `restoreDrillStagingRoot`.
5. Removes only that generated folder on `EXIT`, `INT`, or `TERM`.

The source is never removed. No app service is interrupted.

A failed latest backup or check blocks the drill and pruning. The script never
reports success if restore or status writing fails. It never restores into live
paths automatically.

## Retention and safe pruning

Approved **O04 tier B**:

- `retention.daily=7`
- `retention.weekly=4`
- `retention.monthly=1`
- weekly full check
- restore drill schedule as above

`keep-last 1` is also explicit. The script never uses
`--unsafe-allow-remove-all`. It uses `--group-by=host,paths`. There is no
`--keep-within` and no arbitrary shell.

C04 does not change C01–C03. Defaults:

- `retention.prune=false`
- `retention.pruneApproved=false`
- no prune timer

C02's `prune=false` remains. The old C04 proposal of 10/8/12 is not applied over
O04 tier B.

No pruning happens when:

- the latest backup failed
- the latest full check failed
- the identity is uncertain
- the dry run failed
- the lock is held
- no verified snapshot exists

At least one verified recovery snapshot (`keep-last 1`, latest success) is kept
and checked after `prune`.

### Dry-run plan

```bash
insta-nix-data retention-plan --json
```

This runs real `restic forget --dry-run --json` with:

- `--keep-last 1`
- `--keep-daily 7`
- `--keep-weekly 4`
- `--keep-monthly 1`
- no `--prune`
- no `restic prune`
- no deletion

Output is a sanitized `plan` plus `result=dry-run`, `dry_run=true`, and
`prune=false`. It contains no raw credentials.

`INSTA_NIX_BACKUP_KEEP_DAILY`, `_WEEKLY`, and `_MONTHLY` can match approved Nix
`retention` values. They do not change production values automatically.

`retention-plan` never authorizes pruning.

### Production opt-in

Manual `insta-nix-data prune --approve-prune` requires **all** of these:

1. `retention.prune=true`
2. `retention.pruneApproved=true`
3. `INSTA_NIX_BACKUP_PRUNE_APPROVED=1`. The module sets `true` only if 1 and 2
   are true. Manual runtime accepts `1` or `true`.
4. CLI `--approve-prune`
5. A pinned `repositoryId`, verified `restic cat config`, and matching backup
   and check repository IDs
6. A recorded latest `result=success` backup and check
7. `check_mode=full-read-data` and `full=true`, not sampled
8. An explicit successful snapshot and a post-lock recheck
9. An immediate full `restic check --read-data`
10. The same `flock` and Restic repository lock. Dry run first. No unsafe
    recovery.

The order is `restic forget`, then `restic prune`, `restic check --read-data`,
and snapshot verify. It is not `restic forget --prune`.

`prune` never runs automatically on a schedule. No pruning happens if Restic
output or identity cannot be parsed.

If `forget` succeeds but `prune` fails, the job fails closed. There is no
automatic recovery or undelete. The owner must inspect.

`restic prune --dry-run` exists upstream, but it is not needed after a safe
`forget --dry-run`. Never use production `--unsafe-recover`.

## Backup credential recovery

Keep the backup password, credentials, and recovery key out of:

- the Restic repository
- the Nix store
- app data
- status
- manifests
- logs
- the ISO
- test output

Keep recoverable offline copies under C01 and O03. Retention and pruning cannot
recover a lost independent backup credential. No real credential or recovery key
is recorded here.

## Tests

```bash
nix build --no-link --no-update-lock-file --no-write-lock-file \
  .#checks.x86_64-linux.retention-and-restore-drills
./scripts/validate.sh
```

Synthetic real-Restic tests cover:

- 3 snapshots
- tier-B dry run with no mutation
- full check
- independent status
- explicit restore
- a new target
- byte comparison
- wrong snapshot
- `latest`
- an existing target
- a repository as the destination
- retained snapshot
- no prune after a failed backup, failed check, uncertain identity, or missing
  approval
- fixture-only prune
- post-prune check
- missing or corrupt pack failure

Doctor tests cover stale, malformed, failed, and sampled independent status.
