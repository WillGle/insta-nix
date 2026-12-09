# Operations and recovery runbook

This is an operator guide for the current implementation, not evidence of
production enrollment or lifecycle acceptance. Check [STATUS.md](STATUS.md) for
current limitations and the
[archived ledger](../archive/STATUS-2026-12-10.md) for owner decisions. Stop
when an identity, backup, release signature or recovery prerequisite cannot be
verified.

## Normal deployment and failed deployment

The controlled deployment interface is experimental: plan and status are
read-only, and apply is available only with the explicitly enabled watchdog and
an approved contract digest. Manual rollback requests the watchdog with the
exact approved contract digest. A disposable rollback VM passed both a broken
candidate and a pinned loopback SSH disconnect, with rollback completed and
fixture data preserved. Vault, GC root and boot entry checks were mocked;
separate-controller SSH and real bootloader are unverified. End-to-end
activation and watchdog recovery remain unverified; do not enable it in
production or rely on its watchdog for recovery. Before using a separately
owner-approved deployment method, verify the immutable release, target
identity, current and known-good closures, backup freshness and recovery path.
Review the proposed closure changes and obtain approval for activation. Retain
the known-good boot entry and GC root; follow the
[known-good retention plan](KNOWN-GOOD-RETENTION.md).

If activation fails, preserve the failure evidence and use the console to
select the known-good generation. Verify the system and critical services
before resuming operations. A system generation rollback does not restore
user files, databases, firmware or snapshots; assess those separately.

## Blank or replacement SSD

A disk reporting all space free is not proof it is safe to erase. Use the
[installation guide](../guides/INSTALL.md), independently verify the disk
identity and protected Vault, and verify the release and inventory. The
recovery ISO's `insta-nix-bootstrap` menu guides selection and preflight;
preparation still requires the explicit serial confirmation. A real erase
requires separate owner authorization. Never select a disk by enumeration
order alone.

## Lost key or unavailable Vault

Do not create replacement credentials in Git, the Nix store or logs. Recover
an independently stored credential through the owner's approved process in
[runtime secrets](SECRETS.md), then verify its identity before reenrollment. If
the Vault is unavailable, preserve its data and keep the base system usable; do
not initialize or format it as a repair. See [first boot](FIRST-BOOT.md) and
[retention and restore](RETENTION-AND-RESTORE.md).

## Failed backup or restore

Inspect the backup status and logs without exposing credentials. Resolve the
repository identity, connectivity or capacity problem and run a successful
backup and integrity check before considering the backup current. Follow the
[backup procedure](BACKUP.md). Select an explicit snapshot and restore to a new
staging directory; review content, ownership and the conflict plan before any
separately approved live restore. Follow
[retention and restore](RETENTION-AND-RESTORE.md); do not prune in response to
a failed check.

## Failed boot and manual recovery

Use the firmware console to try the known-good boot entry. If that fails, boot
the approved recovery media, verify its SSH identity and verify the target and
Vault identities before mounting anything. Follow the existing installation
guide's **Recover an existing installation** section for boot repair. Keep
recovery media and the verified release outside the target disk. Stop and seek
owner review if the expected identities or release evidence differ.
