# Application-consistent snapshots (C03)

C03 extends `modules/system/backup` without changing any upstream app.

The normal C02 source list stays separate. C03 creates a restricted temporary
folder, verifies the copy, adds it to Restic, then removes it after backup.

C03 never cleans, truncates, restarts, stops, or rewrites the original sources
or databases. Production remains disabled under C02.

## How it works

`instaNix.backup.appSnapshotPackage` provides `insta-nix-app-snapshot`. It is
also available in recovery.

The scheduled service runs it before `insta-nix-data`.

```text
insta-nix-app-snapshot prepare --applications FILE --staging-root DIR
insta-nix-app-snapshot backup --applications FILE --staging-root DIR
                              --data INSTA_NIX_DATA [--] DATA_ARGS...
insta-nix-app-snapshot cleanup STAGING_ROOT STAGE
```

- `prepare` creates a `run.XXXXXX` folder under an owned, non-symlink, mode
  `0700` staging root. It writes a `snapshot-manifest.json`.
- `backup` removes only that generated stage on success, failure, `SIGINT`, or
  `SIGTERM`. It never touches the source.
- `cleanup` refuses anything outside `STAGING_ROOT/run.*`.
- Custom hooks are absolute executables with structured `args`. There is no
  shell, and hook output is not logged.
- A required hook failure blocks the snapshot. An unavailable or failed
  optional app is listed as omitted.
- No app payload or credential is printed.
- Evaluation and build install or enable nothing.

## Application list

`instaNix.backup.applications` is a list. `enabled` defaults to `false`, and no
apps are enrolled in the laptop backup policy.

Nix generates a non-secret `/etc/insta-nix/backup/applications.json`.

`consistency` is required for every source and application. C02 `sources` also
carry `consistency`, which defaults to `filesystem`.

All source and database paths must be explicit. These are never included
implicitly:

- `~`
- all of `$HOME`
- app IDs
- app data folders
- Nix store paths
- `..`
- secret sources

## Supported kinds

| Kind | What it needs | Consistency |
|---|---|---|
| `atomic-note` | Explicit `source` task file | `flock` |
| `screen-time` | Explicit `database`, `home`, `stateDirectory`, and optional verified `command` | `sqlite-native` |
| `codex-lb` | Explicit `database` | `sqlite-online` |
| `sqlite` | Explicit `database` | `sqlite-online` |
| `flatpak` | Explicit `appId` plus an explicit safe `source` | `manual-export`, `sourceIsExport=true`, `ownerApproved=true` |
| `custom` | Absolute `command`, `args`, and optional `output` | `app-native` |
| `filesystem` | Explicitly selected non-database source | `filesystem` |
| `manual-export` | Already-consistent source, `sourceIsExport=true`, owner approved | no blind live-folder copy |

`consistency=quiesced` is **not** an automatic stop/start. It is rejected for
required apps and omitted for optional apps.

Use `manual-export` or `custom` with an owner-approved app-native safe export.
A separate owner-approved stop/start design would have to restore service state
on every failure and interruption. This implementation never interrupts a
service, and no such hook is enabled.

## What was verified

Evidence comes from the repository's pinned inputs and installed package
source. No real app database was read. No location is guessed.

| App | Storage | Export behavior |
|---|---|---|
| Atomic Note | `$HOME/.atomic_tasks`, `$HOME/.atomic_tasks.done`, lock `$HOME/.atomic_tasks.lock`. No SQLite. | Under the app's shared `flock`, copy tasks and the optional done file to staging, then recheck task bytes. Needs an explicit `source`. Does not claim theme, config, or database files. |
| Screen Time | `SCREEN_TIME_DB`, else `$SCREEN_TIME_STATE_DIR/screen-time.db`, else `$XDG_STATE_HOME/screen-time/screen-time.db`, else `$HOME/.local/state/screen-time/screen-time.db`. | Native `screen-time snapshot --to NEW_DIR --no-config-hash` uses supported `VACUUM INTO`, checks integrity, and writes `screen-time.db` plus a manifest. No checkpoint, restart, or WAL copy. Requires explicit `database`, `home`, and `stateDirectory`. |
| Codex-LB | SQLite/aiosqlite. `CODEX_LB_DATA_DIR` or `$HOME/.codex-lb`; default `store.db`. `CODEX_LB_DATABASE_URL` can override. | Only the database is snapshotted. `encryption.key`, `.env`, OAuth state, conversation archive, and app secrets are not included implicitly. Uses supported online SQLite backup plus `PRAGMA integrity_check`. No `codex-lb-db upgrade`, no restart. |
| Flatpak | `$HOME/.var/app/<app-id>`. App versions differ. | Per-app databases and schemas cannot be inferred. There is no generic safe copy. Needs `appId` plus an explicit already-consistent `source`, owner-approved manual export, and selected app state only. |
| Other user state | No assumed engine. | Use `kind=filesystem` only for verified non-database state. Use `kind=sqlite` only with an explicit database. Use `kind=custom` only with a verified hook. Use `kind=manual-export` only for app-consistent output. Nothing secret-bearing is auto-selected. |

Evidence sources:

- Atomic Note: `atomic-note` 0.1.0 and `rofi-hub` pinned
  `e0321ba97fd25a442e884ac66a2b0e2d8c94e8fe`; package source at
  `crates/atomic-note/share/atomic-note`. The upstream service is enabled
  independently.
- Screen Time: `screen-time` 0.5.0; source at
  `crates/screen-time/src/{paths,db,snapshot,cli}.rs`; upstream user unit
  `screen-time.service`. This repo's generated unit has no override.
- Codex-LB: installed 1.24.0; `app.core.config.settings`, `app.db.session`, and
  `app.db.migrate`. `codex-lb-db` is the migration tool, not a snapshot tool.
  O08 production selection is not inferred.
- Flatpak: 1.18.4; the `.var/app` application-data root is verified. App
  versions differ.

`docs/DEVELOPER-TOOLS.md` confirms that Codex-LB compatibility does not approve
a production source or version under O08.

`docs/ATOMIC_NOTE_USAGE.md` confirms Atomic Note storage. Pinned app source and
Flatpak source confirm that Flatpak is separate from app-owned storage.

Actual per-user overrides must come from owner input. No live path is invented.

## SQLite safety

SQLite databases are **never** backed up by copying only `store.db` or the main
database while WAL is active.

The script never copies these files independently:

- `-wal`
- `-shm`
- `-journal`
- sidecar files
- live app folders

Instead, it uses SQLite's supported online backup (`.backup`,
`sqlite3 -readonly`) to a new staged database. Then it opens the output
read-only and requires `PRAGMA integrity_check == ok`.

It does not checkpoint, truncate, reset a checkpoint, migrate, run `VACUUM INTO`,
run `restic init`, or change the source.

Screen Time uses its own supported native `VACUUM INTO` snapshot, then checks
integrity.

Committed data is included. An active synthetic `BEGIN IMMEDIATE` uncommitted
transaction is not. Known synthetic fixture records survive a staged restore.
C03 does not claim application schema migration.

For apps without a safe online export, `consistency=manual-export` or
`consistency=quiesced` records the need for an app-owned safe export or a
separate owner-approved stop/start. C03 does not pretend otherwise.

No service is interrupted, and no real app is tested. No app secret is copied
unless it sits inside an explicitly selected, app-consistent export. Secrets are
never recommended there. Restic encryption and C01 are not a substitute for
secret review.

## Safety rules

- `set -euo pipefail`
- `umask 077`
- `mktemp`
- mode `0700` outputs
- no `eval`
- no shell command strings
- no environment dump
- no raw app output or logs
- `realpath` canonicalizes the source
- no source or destination is a symlink stage
- output names cannot contain `..`
- output must stay inside the stage
- `EXIT`, `INT`, and `TERM` cleanup removes only the owned stage
- no credentials, tokens, private keys, app secrets, plaintext Wi-Fi, or Restic
  passwords in options, manifests, artifacts, or status
- custom args are not a secret mechanism. C01 is required for protected
  credentials.

There is no live restore and no upstream app change. C04 handles verified
restorable Restic snapshots and restore drills. C03 only proves staged database
restore in synthetic tests.

## Tests

```bash
nix build --no-link --no-update-lock-file --no-write-lock-file \
  .#checks.x86_64-linux.application-consistent-snapshots
./scripts/validate.sh
```

`tests/application-snapshots-test.sh` uses only synthetic data and fake apps. It
covers:

- SQLite WAL with `BEGIN IMMEDIATE`
- uncommitted data does not leak
- committed known records survive
- integrity checks
- original database and WAL stay unchanged
- staged restore
- successful and failed exports
- unavailable apps
- optional omission
- required hook failure
- Atomic Note
- Screen Time
- Flatpak
- cleanup after interruption

No real service is stopped, and no real host data is touched.
