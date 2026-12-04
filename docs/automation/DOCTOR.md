# Read-only doctor

`scripts/doctor.sh` reports machine health. It compares the live system with
the storage policy in `/etc/fstab`.

It is safe to run on a healthy or broken machine. It never:

- writes to the machine
- runs `sudo`
- changes mounts, devices, services, or network state

## Run it

```bash
./scripts/doctor.sh
./scripts/doctor.sh --json
./scripts/doctor.sh --profile laptop-base
```

## Exit codes

| Code | Meaning |
|---|---|
| `0` | All required checks passed. Optional checks may warn or be unknown. |
| `1` | A required check failed or is unknown. |
| `2` | The command line or profile is invalid. |

## JSON report

`--json` uses schema `1`. The report contains:

- `schema`
- `generated_at`
- `profile`
- `status`
- a `summary` with counts per status
- `inventory`, split into `machine` facts and `policy` from `/etc/fstab`
- a `checks` array

Each check has `name`, `required`, `status`, `detail`, and `timestamp`.
Status is one of `pass`, `warn`, `fail`, or `unknown`.

## Profiles

Choose a profile with `--profile`, then `DOCTOR_PROFILE`. If neither is set,
the script picks one:

- A system with Sway or Waybar is `laptop`.
- A recovery system with `restic` is `laptop-base`.
- Anything else is `minimal`.

| Check | laptop | laptop-base | minimal |
|---|---|---|---|
| root, ESP, root capacity, system paths, system units | required | required | required |
| Vault | required | optional | optional |
| zram and swapfile | required | swapfile required | optional |
| SSH listener and authentication policy | required | required | not checked |
| toolchain and native runtime | required | optional | optional |
| backup, network, DNS, user units, GPU, SMART | optional | optional | optional |

## What each check does

- `storage-root`, `storage-esp`, and `storage-vault` compare the mounted
  `MAJ:MIN`, filesystem UUID, and filesystem type with `/etc/fstab`.
  `lsblk` resolves the expected `MAJ:MIN`.
- `root-capacity` reports free bytes and inodes for `/`.
- `swap` reads `/proc/swaps` and checks the profile's zram and swapfile rules.
- `system-paths` checks `/run/current-system`, `/run/booted-system`, and
  `/nix/var/nix/profiles/system`. It warns when a reboot or activation is
  pending.
- `systemd-system` fails when a system unit has failed.
- `systemd-user` is optional. It reports `unknown` when no user bus is
  available, so it is safe over SSH and in recovery.
- `network` and `dns` report the default route and resolver config.
- `ssh` checks the listener, password login, root login, and whether the
  primary user has an `authorized_keys` file. Missing owner keys are a warning,
  not a failure.
- `toolchain` checks the required compiler, runtime, package manager, Restic,
  and `with-nix-runtime` commands on `laptop`.
- `backup` reads `/var/lib/insta-nix/backup/status.json`. A missing file means
  backup is not set up, so it is optional `unknown`. A malformed or stale file
  is a required failure.
- `backup-check` reads
  `/var/lib/insta-nix/backup/check-status.json`. A missing file is optional
  `unknown`. A malformed, failed, stale, or sampled check (`full != true`) is a
  required failure.
- `restore-drill` reads
  `/var/lib/insta-nix/backup/restore-drill-status.json`. A missing file is
  optional `unknown`. A malformed or failed file is a required failure. It
  never restores live data.
- `gpu` reports available DRM render nodes.
- `smart` runs `smartctl --scan` and `smartctl -H` without `sudo`. Permission
  denied is optional `unknown`, never a pass.

This task does not install a daemon, timer, or extra Waybar poller. The later
drift and monitoring task reuses this report instead of starting a second
monitor.

## Settings

| Variable | Default | Purpose |
|---|---|---|
| `DOCTOR_MIN_FREE_BYTES` | `5368709120` | Minimum free bytes on `/` |
| `DOCTOR_MIN_FREE_INODES` | `10000` | Minimum free inodes on `/` |
| `DOCTOR_BACKUP_MAX_AGE_HOURS` | `48` | Maximum backup age |
| `DOCTOR_BACKUP_CHECK_MAX_AGE_HOURS` | `192` | Maximum age of a full integrity check |
| `DOCTOR_RESTORE_DRILL_MAX_AGE_HOURS` | `768` | Maximum age of a staged restore drill |
| `DOCTOR_INCLUDE_IDENTIFIERS` | `0` | Include hostnames, UUIDs, and mount sources |
| `DOCTOR_ROOT` | empty | Fixture root used by tests |
| `DOCTOR_FSTAB` | `$DOCTOR_ROOT/etc/fstab` | Policy file |
| `DOCTOR_PROC_SWAPS` | `$DOCTOR_ROOT/proc/swaps` | Swap table |

## Privacy

By default, the report hides:

- the hostname
- filesystem UUIDs
- mount sources
- swap paths

Set `DOCTOR_INCLUDE_IDENTIFIERS=1` only for output on your own machine. Do not
publish that output. The script never collects or prints serial numbers.

## Backup status file

`/var/lib/insta-nix/backup/status.json` must contain an ISO-8601
`last_success` timestamp:

```json
{ "last_success": "2026-12-02T03:00:00Z" }
```

The backup task writes this file after backup enrollment. Until then, the
doctor reports `unknown` instead of a false green.

## Tests

```bash
nix build --no-link --no-write-lock-file .#checks.x86_64-linux.shell-tests
```

`tests/shell/doctor.bats` uses a fixture root and fake commands. It covers:

- a healthy `laptop`
- `laptop-base` without GUI or toolchain requirements
- a missing Vault
- a wrong UUID
- an unavailable user bus
- a failed service
- malformed command output
- absent, malformed, or stale backup status
- low disk space
- SMART permission denied
- redaction
- an invalid command line

## Desired release drift

An owner-managed `/etc/insta-nix/desired-release.json` can enable read-only
comparison with the expected release. Its exact fields are `schema` (integer
`1`), `revision` (40 lowercase hexadecimal characters), and `system` (the
expected `/nix/store/...-nixos-system-...` path). Provision the record through
an approved process after independently verifying the release; doctor does not
authenticate or create it. Missing or invalid records produce `unknown`.
`release-drift` reports a pending reboot when the desired closure is active but
the booted closure differs, and reports a failure when the active or requested
closure differs. `checkout-drift` compares the checkout HEAD and dirty state to
the desired revision. These checks are optional and do not change anything.
`DOCTOR_DESIRED_RELEASE` and `DOCTOR_CHECKOUT` override the default paths.

## Periodic monitoring

`instaNix.monitor.enable = true` enables an hourly randomized systemd timer on
profiles importing the maintenance module. The bounded, read-only doctor run
writes its redacted report to the system journal; a failed check makes the
oneshot service fail so the condition is visible locally even when offline.
Unknown optional checks do not trigger a failure. Inspect with
`systemctl status insta-nix-health-monitor.service` and
`journalctl -u insta-nix-health-monitor.service`. The monitor does not send
remote notifications or repair drift. It is disabled by default until enabled
in configuration; no live activation is performed by editing the configuration.

The app checks run the existing reconcilers with `--plan --read-only` in the
current user's scope. Root checks system Flatpaks; a regular user checks user
Flatpaks and external tools. Other scopes, failed plans and unavailable tools
are `unknown`. Plans do not create status files or remove unmanaged extras.
