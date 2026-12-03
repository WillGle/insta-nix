# C04 retention, integrity checks, and restore drills

C04 extends `modules/system/backup` and `install/data.sh`. Restic **0.18.1**
(pinned nixpkgs) `forget`, `prune`, `check`, `snapshots`, and `restore`
semantics were checked with `restic ... --help`. No production repository is
enabled. All tests use temporary synthetic Restic repositories. Only an
explicitly approved test fixture exercises actual `restic forget` + `restic
prune`; no agent runs production pruning.

## Schedules

Production remains C02-disabled. When independently enrolled, the same lock
and credentials protect separate units:

- `insta-nix-backup` daily + C03, `insta-nix-backup.timer`.
- `insta-nix-backup-check` **weekly full integrity**, `insta-nix-backup-check.timer`.
- `insta-nix-restore-drill` **monthly staged restore drill**, `insta-nix-restore-drill.timer`.
- `checkSchedule="weekly"`, `restoreDrillSchedule="monthly"`, `Persistent=true`,
  `FixedRandomDelay=true`, bounded `checkRandomizedDelaySec` /
  `restoreDrillRandomizedDelaySec`, `AccuracySec=1m`, oneshot `Restart=no`.
- no overlapping runs: shared `flock -n`, oneshot, no repository `--no-lock`,
  one `restic` operation at a time. Checks also use the same C02 lock.
- `restore-drill` `After=insta-nix-backup-check.service`, but does not require
  a just-completed check; it verifies recorded status. No live restore.

The original C04 specification proposed monthly restore drills. Existing O04
tier-B policy calls for weekly integrity checks plus quarterly restore drills;
choose the owner-approved schedule before production, without weakening safety.
The current default here is `monthly`, matching the original C04 proposal.

## Full vs sampled integrity

`data.sh check` preserves C02 behavior and always adds `--read-data` by
default (`full-read-data`, `full=true`). This reads all repository data, not
just metadata, and is what weekly scheduling uses.
`data.sh check --read-data-subset N|n/t|N%` uses verified Restic 0.18.1
`--read-data-subset`, records `check_mode=sampled-read-data`, `full=false`,
and **never calls it full**. A sampled check cannot authorize pruning or
satisfy doctor's `full-read-data` requirement. Restic `check` itself verifies
repository structure. For large repositories, use periodic sampled checks
**plus** periodic full `--read-data` verification; never claim sampled coverage
is full. Missing/corrupt data makes check failure status and no prune.
Weekly full default is feasible-safe; large repos may explicitly choose
owner-approved sampled weekly + full monthly scheduling, but then cannot prune
on sampled-only evidence.

## Independent status

- Backup: `instaNix.backup.statusPath`, default
  `/var/lib/insta-nix/backup/status.json`; `last_success` +
  `last_success_snapshot`.
- Integrity: `checkStatusPath`, default `check-status.json`; independent
  `last_success`, `check_mode`, `full`, `checked_at`, `last_attempt`, `result`,
  repository ID. `last_success_check` semantics are represented by top-level
  `last_success`, separate from backup.
- Restore: `restoreDrillStatusPath`, default `restore-drill-status.json`;
  independent `last_success`, `last_attempt`, `snapshot_id`,
  `last_success_snapshot`, `full_restore=true`, `verification`, repository ID.
- Failed checks/restores record `result=failure`, preserve previous success,
  never advance `last_success`, and no raw app/credential output.
- `scripts/doctor.sh` `backup-check`, `restore-drill`; absent optional unknown,
  malformed/failed/stale required failure. `DOCTOR_BACKUP_CHECK_MAX_AGE_HOURS`
  default 192; `DOCTOR_RESTORE_DRILL_MAX_AGE_HOURS` default 768. Backup
  freshness remains independently `DOCTOR_BACKUP_MAX_AGE_HOURS`.
- No `restic` output/credential logs are emitted; C01 protected password file;
  no `RESTIC_PASSWORD`, `RESTIC_PASSWORD_COMMAND`, embedded URL credentials,
  repository URL in status, or secret-bearing artifact. Backup storage
  credentials/recovery key must be stored separately and recoverably, not in
  the backup repository; C01 production enrollment remains required.

## Restore drills

CLI preserves C02 `restic restore --verify` behavior and adds:

```text
data.sh restore SNAPSHOT_ID NEW_STAGING_DIRECTORY
data.sh restore-drill SNAPSHOT_ID NEW_STAGING_DIRECTORY [--status PATH] [--json]
```

- snapshot ID is explicit 8–64 hex; **`latest` is rejected**; no `snapshot:subdir`
  or `--delete`; no automatic restore; no live source overwrite; `restic
  snapshots` verifies ID first.
- target must not exist; `mkdir`, `umask 077`, canonical `realpath`, no symlink;
  new owned staging; no output inside repository; no Vault/root/Nix store;
  no `--overwrite` live behavior; no `--delete`.
- `restic restore --verify` compares restored content; fixture byte comparison
  and known synthetic record checks are run. `restic check` verifies repository.
- scheduled `insta-nix-restore-drill` reads latest successful backup +
  successful **full** check + explicit snapshot ID, verifies repository identity,
  creates a new `mktemp` staging directory under `restoreDrillStagingRoot`, and
  cleans only that generated staging directory on EXIT/INT/TERM. Source is
  never removed. No app service interrupted.
- latest backup/check failure blocks drill and pruning. No output says success
  if restoration/status writing fails. No automatic restore into live paths.

## Retention and safe pruning

Approved **O04 tier B**: `retention.daily=7`, `retention.weekly=4`,
`retention.monthly=1`, weekly full check, restore drill schedule as above.
`keep-last 1` is explicit in addition; `--unsafe-allow-remove-all` is never
used; `--group-by=host,paths`; no `--keep-within` or arbitrary shell. C04 does
not change C01-C03. `retention.prune=false`, `retention.pruneApproved=false`,
and no prune timer by default. C02's `prune=false` remains. The old C04
proposed 10/8/12 is not applied over O04 tier B. No pruning on latest backup
failure, latest full-check failure,
uncertain identity, failed dry-run, lock contention, or missing verified
snapshot. At least one verified recovery snapshot (`keep-last 1`, latest
success) is preserved and checked after `prune`.

### Dry-run plan

```bash
insta-nix-data retention-plan --json
```

Runs actual `restic forget --dry-run --json` with `--keep-last 1`, `--keep-daily
7`, `--keep-weekly 4`, `--keep-monthly 1`, no `--prune`, no `restic prune`, no
deletion. Output is sanitized `plan` + `result=dry-run`, `dry_run=true`,
`prune=false`; no raw credentials. `INSTA_NIX_BACKUP_KEEP_DAILY`, `_WEEKLY`,
`_MONTHLY` can match approved Nix `retention` values; no automatic production
value changes. `retention-plan` itself never authorizes pruning.

### Explicit production opt-in

Manual separate `insta-nix-data prune --approve-prune`, requires **all**:

1. `retention.prune=true`;
2. `retention.pruneApproved=true`;
3. `INSTA_NIX_BACKUP_PRUNE_APPROVED=1` (module sets `true` only if 1+2; manual
   runtime `1`/`true`);
4. CLI `--approve-prune`;
5. pinned `repositoryId`, verified `restic cat config`, matching backup/check
   repository IDs;
6. recorded latest `result=success` backup + check;
7. full `check_mode=full-read-data`, `full=true`, not sampled;
8. explicit successful snapshot + post-lock recheck;
9. immediate full `restic check --read-data`;
10. same `flock`/restic repository lock; dry-run first; no unsafe recovery.

Not `restic forget --prune`; `restic forget` then `restic prune`, `restic
check --read-data`, snapshot verify. `prune` never automatically runs on
schedule. No pruning if `restic` output/identity cannot be parsed. Failure
after `forget` before `prune` fails closed but no automatic recovery/undelete;
owner must inspect. `restic prune` `--dry-run` is available upstream but not
needed after safe `forget --dry-run`; no production `--unsafe-recover`.

## Backup storage credential recovery

Independent backup password/credential and recovery key are **not** stored in
the restic repository, Nix store, app data, status, manifest, logs, ISO, or
test output. Keep recoverable offline/separate copies under C01/O03; retention
and pruning cannot recover a lost independent backup credential. No actual
credential or recovery key is recorded here.

## Tests

```bash
nix build --no-link --no-update-lock-file --no-write-lock-file \
  .#checks.x86_64-linux.retention-and-restore-drills
./scripts/validate.sh
```

Synthetic actual-Restic tests cover 3 snapshots, tier B dry-run/no mutation,
full check, independent status, explicit restore, NEW target, byte comparison,
wrong snapshot, `latest`, existing target, repository destination, retained
snapshot, no prune on failed backup/check/uncertain identity/no approval,
fixture-only prune, post-prune check, missing/corrupt pack failure.
Doctor tests cover stale/malformed/failed/sampled independent status.
