# First boot and staged restore (in progress)

D05 is not ready for production. The base health checker has a separate
disabled-by-default systemd unit, and an experimental restore application
command is available for fixtures. Missing
secrets, Vault, backup enrollment or deployment approval must stop the relevant
step without marking it complete. Existing system and user services retain
their own authorization and scope.

The optional `instaNix.firstBoot` module requires an explicitly approved
`expectedBaseSystem` before it can be enabled. Its base service runs the
existing laptop-base doctor and checks the booted system against that closure.
It is not a complete release-signature, inventory, or Vault verification, and
it does not enroll secrets, deploy, install applications, or restore data. A
separate opt-in `verifySecrets` unit requires a C01 checker and explicit
non-secret manifest containing at least one required enrolled secret; it checks
metadata only after revalidating the base. It never creates credentials.
The optional `verifyVault` unit requires an explicit inventory path, digest,
whole-disk by-id and serial. It checks existing boot and Vault mounts using the
read-only inventory helper. It does not mount or modify disks. Both units remain
under development and are disabled by default.
If the module is explicitly enabled, separate timers start and retry these
read-only checks at hourly intervals, independently of multi-user boot. They
allow time for signed release verification without a tight restart loop or
making a successful check an installation approval.
The experimental `insta-nix-first-boot-deployment` command can record an
already booted, signed release after rechecking base health, secrets metadata
and Vault. It does not activate a generation. An optional transition config
and independently approved SHA-256 let the base timer accept a different
booted and active generation only after verifying its signed release and
running base health checks. Configure `instaNix.firstBoot.transitionConfig`
and `transitionSha256` together, and pass the matching `--transition-config`
and `--transition-sha256` to manual staging and restore commands. Without
these, a different booted generation fails the base check.

The non-secret JSON config has exactly these string fields: `bundle`,
`manifest_digest`, `trust_anchor`, `trust_anchor_digest`, `identity`,
`revision`, `tag`, `profile`, `expected_inventory_digest`, and
`expected_system`. The path must be absolute and contain no symlinks. Its
digest is an independent owner approval input, not a value learned from the
bundle. This transition is untested and is not a deployment workflow.
The experimental `insta-nix-first-boot-reconcile-system` command defaults to
printing the selected system, executable, manifest, owner UID and input-bound
approval digest; `--apply` requires that exact digest
and rechecks the recorded signed deployment and system closure. It can also
select user Flatpaks or developer tools; those tasks use a worker with the
approved user's UID and keep the root journal in the controller. This path and
its session environment have not been tested and are not production-ready.
When enabled, `insta-nix-first-boot-status` prints recorded task state without
creating state files. Its `liveVerification` field is `not-run`: a recorded
completion alone does not establish current health. The status output also
flags login, OAuth, MFA and application-level restore verification for owner
review; applicability is unknown until the owner checks each application.

The development-only restore preview reads a schema-1 JSON file with an
absolute staging directory and explicitly selected mappings, for example:

```json
{
  "schema": 1,
  "staging": "/example/staged-snapshot",
  "snapshot": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
  "credentialPolicy": "excluded",
  "mappings": [
    {"source": "documents", "destination": "/example/user/Documents", "uid": 1000, "gid": 1000}
  ],
  "sqlite": ["documents/example.sqlite"]
}
```

Run `python3 install/first_boot_restore_plan.py /absolute/path/to/mappings.json`.
The example paths and IDs are illustrative only; they are not approvals or
machine inventory. The command reports existing destinations as conflicts,
rejects unsafe mappings, and writes no restore data. Exit 0 means the preview
found no existing destination, 1 means a conflict, and 2 means invalid or
unavailable input. Without `--state-dir`, the preview does not establish that
the staging directory is a verified backup or approve a restore. A full
lowercase snapshot ID, selected content and metadata, and the destination
parent's device and inode are bound to the review digest. The experimental
writer rechecks these values; the preview lists nested symlink paths and targets
for review. The digest itself is neither approval nor proof
of snapshot provenance.
With `--state-dir`, the preview requires an explicit snapshot ID and rechecks
the private staging receipt, journal entry and full staging fingerprint. This
is local recorded evidence from a previous C04 verified restore; it does not
reconnect to the repository or authorize copying into live destinations.
Passing `--approve-review` with the exact displayed review digest records an
explicit approval only if the staging receipt still matches and all target
paths remain conflict-free. The owner must declare `credentialPolicy` as
`excluded` or `enrolled`; the tool does not detect credentials automatically.
For `enrolled`, both review approval and apply additionally require
`--confirm-credentials` with the exact review digest, alongside the existing
C01 enrollment checks. The separate experimental
`insta-nix-first-boot-restore-apply` command requires that same digest via
`--apply-review`, rechecks the receipt and mappings, and publishes each target
with atomic no-replace semantics. It also requires the original base, secrets
and Vault arguments and rechecks their journal bindings and live conditions
before each mapping. After interruption it accepts an existing
target only if content, modes and ownership match the reviewed mapping. The
implementation preserves nested symlinks without following them, but rejects
top-level symlink mappings, special files, extended attributes, hard-linked
files and special permission bits rather than silently losing their metadata.
The destination parent and
its ancestors must not be concurrently writable by untrusted actors: a rename
can still occur between the last identity check and publication. Review,
approval and apply are untested and are not ready for production use.
Successful copies may leave an empty, root-private `.insta-nix-restore-*`
container when the destination parent is writable by another principal; inspect
and remove such containers manually. Partial containers are also retained.

The experimental `insta-nix-first-boot-stage` command defaults to a read-only
plan. Its explicit `--apply` additionally requires `--confirm-snapshot` with
the full snapshot ID, a pinned C04 repository ID in the enrolled environment,
and fresh base, secrets and Vault checks. It restores only to a new private
staging directory and never applies mappings to live data. An interrupted or
failed restore leaves any partial staging directory for manual inspection.
This command and its journal integration have not yet passed D05 validation.
The optional `sqlite` list selects offline exports under mapped sources for
structural integrity checks; sidecars and corrupt databases are rejected. It
must include plaintext SQLite databases detected by their file header in mapped
sources. Detection does not identify encrypted SQLite or other database formats;
the owner must identify those separately. It does not prove backup provenance
or application-level correctness.

The disposable VM fixture is available as `nix build --no-link .#first-boot-vm`.
It covers only the synthetic journal, user-scope, failure and restore cases
listed in the [archived ledger](../archive/STATUS-2026-12-10.md). It is not
currently a required release-gate check and does not establish complete D05
acceptance.

## Restore ordering and owner actions

Until D05 orchestration and acceptance are implemented, this is a manual
recovery sequence, not an automatic first-boot procedure:

1. Verify the base, boot disk and Vault, then enroll required credentials
   separately through C01. Do not restore credentials implicitly.
2. Verify the selected backup and stage it in a private directory. Inspect the
   application-specific export instructions in
   [APPLICATION-SNAPSHOTS.md](./APPLICATION-SNAPSHOTS.md); check selected
   SQLite exports before approving paths.
3. Stop the affected application or service and confirm it cannot write while
   the selected data is restored. Review the mappings, destination conflicts,
   ownership and exact digest. Apply only the reviewed paths and verify the
   restored data before starting the service again.
4. Start services in dependency order, then perform application-level checks.
   Login, OAuth authorization and MFA remain pending actions for the owner;
   restored data and a successful file copy do not complete them.

If any step fails, leave the affected service stopped until the owner has
inspected the failure and chosen a recovery action. The current prototype does
not stop or start application services and does not track those manual actions.

## Experimental acceptance contract

`insta-nix-first-boot-acceptance` defaults to a read-only plan that prints the
contract SHA-256 and owner-action states. An explicit `--apply
--confirm-contract SHA256` checks recorded and live deployment,
reconciliation and restore conditions before writing the acceptance marker.
It refuses pending owner actions. This prototype is untested.

The contract is a schema-1 JSON object with `release` using the transition
fields above, `base` containing `expected_system`, `transition_config`,
`transition_sha256`, `secret_manifest`, `secret_checker`, `inventory`,
`inventory_sha256`, `disk_by_id`, and `disk_serial`, plus `restoreManifest`
and the approved `restoreReview` digest. `reconcile` contains exactly
`system-apps`, `user-apps`, and `tools`, each with `executable`, `manifest`,
and numeric `owner_uid`. `ownerActions` contains `login`, `oauth`, `mfa`, and
`applicationVerification`, each set to `pending`, `completed`, or
`not-applicable`; the owner must attest to those values when confirming the
contract. Use JSON null for both transition fields when no transition applies.
