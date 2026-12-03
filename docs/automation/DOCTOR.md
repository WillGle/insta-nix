# Read-only doctor

`scripts/doctor.sh` reports machine health and compares live facts with the
desired storage policy in `/etc/fstab`. It is safe to run on a healthy or a
broken system: it never writes to the machine, never invokes `sudo`, and never
changes mounts, devices, services, or network state.

```bash
./scripts/doctor.sh
./scripts/doctor.sh --json
./scripts/doctor.sh --profile laptop-base
```

Exit status:

| Status | Meaning |
|---|---|
| `0` | every required check passed (optional checks may warn or be unknown) |
| `1` | a required check failed or is unknown |
| `2` | invalid command line or profile |

`--json` emits schema `1`. The report includes `schema`, `generated_at`,
`profile`, `status`, a per-status `summary`, an `inventory` split into
`machine` facts and `policy` from `/etc/fstab`, and a `checks` array. Every
check has `name`, `required`, `status` (`pass`, `warn`, `fail`, `unknown`),
`detail`, and `timestamp`.

## Profiles

The profile is chosen with `--profile`, then `DOCTOR_PROFILE`, otherwise
auto-detected from the current system. Auto-detection treats a system with
Sway or Waybar as `laptop`, a recovery system with `restic` as `laptop-base`,
and anything else as `minimal`.

| Check | laptop | laptop-base | minimal |
|---|---|---|---|
| root, ESP, root capacity, system paths, system units | required | required | required |
| Vault | required | optional | optional |
| zram and swapfile | required | swapfile required | optional |
| SSH listener and authentication policy | required | required | not checked |
| toolchain and native runtime | required | optional | optional |
| backup, network, DNS, user units, GPU, SMART | optional | optional | optional |

## Checks

- `storage-root`, `storage-esp`, `storage-vault` compare the mounted
  `MAJ:MIN`, filesystem UUID, and filesystem type with `/etc/fstab`. Expected
  `MAJ:MIN` is resolved through `lsblk`.
- `root-capacity` reports free bytes and inodes for `/`.
- `swap` reads `/proc/swaps` and checks the profile's zram/swapfile policy.
- `system-paths` checks `/run/current-system`, `/run/booted-system`, and
  `/nix/var/nix/profiles/system`, and warns when a reboot or activation is
  pending.
- `systemd-system` fails on failed system units. `systemd-user` is optional and
  reports `unknown` when no user bus is available, so it is safe over SSH and in
  recovery.
- `network` and `dns` report a default route and resolver configuration.
- `ssh` checks the configured listener, password authentication, root login,
  and whether the primary user has an `authorized_keys` file. Missing owner keys
  are a warning, not a failure.
- `toolchain` checks the required compiler, runtime, package-manager, Restic,
  and `with-nix-runtime` commands on `laptop`.
- `backup` reads `/var/lib/insta-nix/backup/status.json`. An absent file means
  backup is not enrolled and is reported as optional `unknown`. A malformed or
  stale status is a required failure.
- C04 `backup-check` independently reads
  `/var/lib/insta-nix/backup/check-status.json`; absent is optional `unknown`,
  malformed/failed/stale or sampled (`full != true`) is required failure.
- C04 `restore-drill` independently reads
  `/var/lib/insta-nix/backup/restore-drill-status.json`; absent is optional
  `unknown`, malformed/failed/stale is required failure. No live restore.
- `gpu` reports available DRM render nodes.
- `smart` runs `smartctl --scan` and `smartctl -H` without `sudo`. Permission
  denial is reported as optional `unknown`, never as a pass.

No daemon, timer, or extra Waybar poller is installed by this task. Scheduled
monitoring is added later by the drift/monitoring task, which reuses this
report instead of starting a second monitor.

## Thresholds and fixtures

| Variable | Default | Purpose |
|---|---|---|
| `DOCTOR_MIN_FREE_BYTES` | `5368709120` | minimum free bytes on `/` |
| `DOCTOR_MIN_FREE_INODES` | `10000` | minimum free inodes on `/` |
| `DOCTOR_BACKUP_MAX_AGE_HOURS` | `48` | maximum backup age |
| `DOCTOR_BACKUP_CHECK_MAX_AGE_HOURS` | `192` | maximum full integrity-check age |
| `DOCTOR_RESTORE_DRILL_MAX_AGE_HOURS` | `768` | maximum staged restore-drill age |
| `DOCTOR_INCLUDE_IDENTIFIERS` | `0` | include hostnames, UUIDs, and mount sources |
| `DOCTOR_ROOT` | empty | fixture root used by tests |
| `DOCTOR_FSTAB` | `$DOCTOR_ROOT/etc/fstab` | policy file |
| `DOCTOR_PROC_SWAPS` | `$DOCTOR_ROOT/proc/swaps` | swap table |

By default the report redacts the hostname, filesystem UUIDs, mount sources,
and swap paths. Set `DOCTOR_INCLUDE_IDENTIFIERS=1` only for owner-local output;
do not publish that output. Serial numbers are never collected or printed.

## Backup status contract

`/var/lib/insta-nix/backup/status.json` must contain an ISO-8601
`last_success` timestamp:

```json
{ "last_success": "2026-12-02T03:00:00Z" }
```

The file is written by the backup task when backup enrollment exists. Until
then the doctor reports `unknown` instead of a false green.

## Tests

```bash
nix build --no-link --no-write-lock-file .#checks.x86_64-linux.shell-tests
```

`tests/shell/doctor.bats` uses a fixture root and fake commands to cover a
healthy `laptop`, `laptop-base` without GUI/toolchain requirements, missing
Vault, wrong UUID, unavailable user bus, failed service, malformed command
output, absent/malformed/stale backup, low disk space, SMART permission denial,
redaction, and invalid CLI.
