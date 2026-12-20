# Operations and recovery runbook

This is an operator guide, not proof of production enrollment or acceptance.
Check [STATUS.md](STATUS.md) for current limits. Stop when an identity, backup,
release signature, or recovery prerequisite cannot be verified.

## Install or replace a disk

Use the [installation guide](../guides/INSTALL.md). A disk that reports free
space is not proof it is safe to erase. Verify the disk identity and protected
Vault first. The recovery ISO menu guides selection and preflight; preparation
still requires the explicit `ERASE <serial>` confirmation. Never choose a disk
by enumeration order. A real erase needs owner authorization.

## Failed boot

Use the firmware console to select the last good generation. If that fails,
boot the approved recovery media. Verify the target and Vault identities
before mounting anything. Use the **Recover an existing installation** section
of the installation guide for boot repair.

A generation rollback does not restore user files, databases, firmware, or
snapshots. Check those separately.

## Reclaim Nix store space

Use `make clean` to remove build links and garbage-collect generations older
than 14 days. Use `make optimize` to hard-link duplicate files in the Nix
store. Both commands use `sudo` and can be run on demand; keep old generations
when a rollback is still needed. Automatic weekly GC uses the same 14-day
retention, and store optimisation is already enabled.

## Lost key or unavailable Vault

Do not create replacement credentials in Git, the Nix store, or logs. Recover
an independently stored credential through the approved process in
[runtime secrets](SECRETS.md). Verify its identity before reenrollment.

If the Vault is unavailable, keep its data and the base system usable. Do not
format it as a repair. See [retention and restore](RETENTION-AND-RESTORE.md).

## Failed backup or restore

Inspect the status and logs without exposing credentials. Fix the repository
identity, connectivity, or capacity problem. Run a successful backup and
integrity check before treating the backup as current. Follow the
[backup procedure](BACKUP.md).

Restore to a new staging directory. Review the content, ownership, and conflict
plan before any separately approved live restore. Follow
[retention and restore](RETENTION-AND-RESTORE.md). Do not prune in response to
a failed check.
