# C03 application-consistent snapshots

C03 extends `modules/system/backup` without modifying any upstream application.
The normal C02 source allowlist remains separate; application-consistent output
is created in a new restricted temporary directory, added to Restic only after
it has been verified, and removed after backup. Original sources and databases
are never cleaned, truncated, checkpointed destructively, stopped, restarted,
or rewritten by this adapter. Production remains disabled under C02.

## Packaged hook

`instaNix.backup.appSnapshotPackage` exposes `insta-nix-app-snapshot`; it is also
available in recovery. The scheduled service invokes it before `insta-nix-data`.

```text
insta-nix-app-snapshot prepare --applications FILE --staging-root DIR
insta-nix-app-snapshot backup --applications FILE --staging-root DIR
                              --data INSTA_NIX_DATA [--] DATA_ARGS...
insta-nix-app-snapshot cleanup STAGING_ROOT STAGE
```

`prepare` creates a `run.XXXXXX` directory under an owned, non-symlink,
mode-0700 staging root and emits a `snapshot-manifest.json`. `backup` cleans
only that generated stage on success, failure, `SIGINT`, or `SIGTERM`, never
source. `cleanup` refuses anything outside `STAGING_ROOT/run.*`. Custom hooks
are absolute executables with structured `args`, no shell, and hook output is
not logged. Required hook failure blocks snapshot success; optional unavailable
or failed apps are explicitly omitted. No app payload or credential is printed.
Nothing is installed or enabled by evaluation/build.

## Application inventory

`instaNix.backup.applications` is a list; `enabled` defaults to `false`, and no
apps are enrolled in the workstation profile. Nix generates non-secret
`/etc/insta-nix/backup/applications.json`. `consistency` is required and is
recorded for every source/application. C02 `sources` also carry `consistency`
(default `filesystem`). Absolute source/database paths are explicit; `~`, all
`$HOME`, app IDs, app data directories, Nix store paths, `..`, and secret
sources are not implicitly included.

Supported `kind` values:

- `atomic-note`: explicit `source` task file; `consistency=flock`.
- `screen-time`: explicit `database`, `home`, `stateDirectory`, and optional
  verified `command`; `consistency=sqlite-native`.
- `codex-lb`: explicit `database`; `consistency=sqlite-online`.
- `sqlite`: explicit `database`; `consistency=sqlite-online`.
- `flatpak`: explicit `appId` plus explicit safe `source`;
  `consistency=manual-export`, `sourceIsExport=true`, `ownerApproved=true`.
- `custom`: absolute `command`, `args`, optional `output`;
  `consistency=app-native`.
- `filesystem`: explicitly selected non-database source; `consistency=filesystem`.
- `manual-export`: already-consistent source, `sourceIsExport=true`, owner
  approved; no blind live-directory copy.
- `consistency=quiesced`: **not an automatic stop/start**. It is rejected for
  required apps and omitted for optional apps. Use `manual-export` or `custom`
  with an owner-approved app-native safe export. Any separately owner-approved
  stop/start design must restore service state on every failure/interruption;
  this implementation never interrupts a service and no such hook is enabled.

### Verified inventory and storage locations

Evidence is from the repository's pinned inputs and installed package source;
no real application database was read. No location is guessed.

| Application | Version/source verified | Actual storage and export |
|---|---|---|
| Atomic Note | `atomic-note` 0.1.0; `rofi-hub` pinned `e0321ba97fd25a442e884ac66a2b0e2d8c94e8fe`; pinned `crates/atomic-note/share/atomic-note`; service disabled/enabled independently by upstream | `$HOME/.atomic_tasks`, `$HOME/.atomic_tasks.done`, app lock `$HOME/.atomic_tasks.lock`; no SQLite. Under the app's shared `flock`, copy tasks and optional done file to staging and recheck task bytes. Explicit `source`; no theme/config/database claims. |
| Screen Time | `screen-time` 0.5.0; pinned `crates/screen-time/src/{paths,db,snapshot,cli}.rs`; upstream user `screen-time.service` | `SCREEN_TIME_DB`, else `$SCREEN_TIME_STATE_DIR/screen-time.db`, else `$XDG_STATE_HOME/screen-time/screen-time.db`, else `$HOME/.local/state/screen-time/screen-time.db`; explicit `SCREEN_TIME_STATE_DIR`. This repository's generated unit has no override. Native `screen-time snapshot --to NEW_DIR --no-config-hash` uses supported `VACUUM INTO`, checks `integrity_check`, emits `screen-time.db` + manifest. No `screen-time checkpoint`, no restart, no WAL copying. Explicit `database`, `home`, `stateDirectory` required. |
| Codex-LB | Installed **1.24.0** verified; `app.core.config.settings`, `app.db.session`, `app.db.migrate`; `codex-lb-db` is migration, **not** snapshot; O08 production tool selection is not inferred | SQLite/aiosqlite; `CODEX_LB_DATA_DIR` or `$HOME/.codex-lb`, default `store.db`, `CODEX_LB_DATABASE_URL` can override; explicit `database`. Only DB is snapshotted; `encryption.key`, `.env`, OAuth state, conversation archive, and all app secrets are not implicitly included. Supported online SQLite backup + `PRAGMA integrity_check`. No `codex-lb-db upgrade`, no app restart. |
| Flatpak | Flatpak **1.18.4**; `.var/app` application-data root verified; app versions differ | `$HOME/.var/app/<app-id>`. Per-app databases/schemas cannot be inferred. No generic safe copy. `appId` + explicit already-consistent `source`, owner-approved manual export; selected app state only. No app-owned DB without app safe export. |
| Other user state | No assumed engine | `kind=filesystem` only for verified non-DB state; `kind=sqlite` only with explicit DB; `kind=custom` only with verified hook; `kind=manual-export` only for app-consistent output. Nothing secret-bearing is auto-selected. |

`docs/DEVELOPER-TOOLS.md` confirms Codex-LB known compatibility does not
approve production source/version under O08. `docs/ATOMIC_NOTE_USAGE.md`
confirms Atomic Note storage. `docs/ATOMIC_NOTE_USAGE.md`, pinned app source,
and Flatpak source confirm Flatpak is separate from app-owned storage. Actual
per-user overrides must be supplied by owner input; no live path is invented.

## SQLite correctness

SQLite databases are **never** backed up by copying only `store.db` or main DB
while WAL is active. `-wal`, `-shm`, `-journal`, sidecar files, or live app
directories are never copied independently. The adapter invokes SQLite's
supported **online backup** (`.backup`, `sqlite3 -readonly`) to a new staged
DB, then opens output read-only and requires `PRAGMA integrity_check == ok`.
No checkpoint/truncate/checkpoint reset, migration, `VACUUM INTO` by this
wrapper, `restic init`, or source modification is performed. Screen Time uses
its own supported native `VACUUM INTO` snapshot, then verifies integrity.
Committed data is included; an active synthetic `BEGIN IMMEDIATE` uncommitted
transaction is not; known synthetic fixture records survive staged restore.
Application schema migration is not claimed.

For apps without safe online export, `consistency=manual-export` or
`consistency=quiesced` records the need for app-owned safe export or separate
owner-approved stop/start; C03 does not pretend. No service interruption or
real-app testing occurs. No app-specific secret is copied unless it is inside
an explicitly selected, app-consistent export (never recommended for secrets);
Restic encryption/C01 is not a substitute for secret review.

## Safety and restore

- `set -euo pipefail`, `umask 077`, `mktemp`, mode-0700 outputs, no `eval`, no
  shell command strings, no environment dump, no raw app output/logs.
- `realpath` canonicalizes source; no source or destination is a symlink stage.
- Output names cannot contain `..`, output is checked inside stage.
- `EXIT`/`INT`/`TERM` cleanup removes only owned stage.
- No credentials, tokens, private keys, app secrets, plaintext Wi-Fi, or
  Restic passwords are stored in options/manifests/artifacts/status. Custom
  args are not a secret mechanism; C01 is required for protected credentials.
- No live restore and no upstream app modification. C04 later handles verified
  restorable Restic snapshots/restore drills; C03 only proves staged DB restore
  in synthetic tests.

## Tests

```bash
nix build --no-link --no-update-lock-file --no-write-lock-file \
  .#checks.x86_64-linux.application-consistent-snapshots
./scripts/validate.sh
```

`tests/application-snapshots-test.sh` uses only synthetic data/fake apps:
SQLite WAL active `BEGIN IMMEDIATE`, uncommitted non-leak, committed known
records, integrity, original DB/WAL unchanged, staged restore, successful and
failed export, unavailable app, optional omission, required hook failure,
Atomic Note, Screen Time, Flatpak, and cleanup after interruption. No real
service is stopped or real host data is touched.
