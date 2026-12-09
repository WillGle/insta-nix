# Resumable installation controller

Status: D04 is complete for disposable-VM acceptance (2026-12-03 UTC).

The existing `install.sh` commands are still the supported manual interface.

The controller adds separate phases:

- `--apply` (preflight only)
- `--prepare`
- `--mount`
- `--install`
- `--resume`
- `--verify-boot`

The full workflow passed disposable-VM end-to-end tests in both attachment
orders.

It has **not** been tested with:

- the actual D03 recovery ISO
- an actual release-builder publication
- separate-controller networking
- production trust or enrollment
- owner-operated physical hardware

The controller does not reboot the machine. These commands do not authorize a
physical install. Production use needs the owner's inventory, trust, backup, and
SSH host identity decisions.

Resume never formats a disk.

## Plan and status

`--plan` and `--dry-run` report the phases without changing state.

If you supply the complete phase arguments, either command prints a JSON plan
with the exact release, target identity, trust pins, and paths.

The plan does **not**:

- inspect those paths or devices
- verify the release
- grant approval
- create an operation UUID

Review its `pending` items before applying.

For each explicit phase, pass the same inputs shown by
`bash install/orchestrate.sh --apply --help`.

The journal folder must already exist on suitable external storage with mode
`0700`.

`--apply` creates a new operation and runs preflight. Review the operation ID
with `--status` before using `--prepare`.

Preparation asks for approval tied to:

- that operation ID
- the disk serial
- the manifest digest

It then asks for the existing installer's serial confirmation.

`--mount` and `--install` recheck the journal and the relevant device state.

`--resume`:

- inspects or reconciles verified state
- may finish missing mounts
- may retry an interrupted install after revalidating the release and mounts
- never invokes preparation

After an owner-operated reboot, `--verify-boot` needs
`--confirm-rebooted OPERATION_UUID`, a locally inspectable target and external
staging, and the bound known-hosts pin.

It verifies the base over SSH and reports handoff. It does not provision the
workstation.

Until that point, phase commands return nonzero even when the phase succeeds.
The JSON output includes the phase result.

A controller without local visibility of the target disk is not supported yet.

The remote metadata folder must include:

- the authenticated `inventory.json`
- `release`
- `SHA256SUMS`

The SSH check pins the inventory digest and verifies the booted disk and Vault
on the target itself.

The target checkout must be clean at the exact release commit before its
verification scripts run. Git and `jq` must be available on the target. The
`laptop-base` recovery profile includes both.

Stage these files on the installed system before the owner-operated reboot,
using the paths bound to the operation. A metadata folder on a filesystem
independent of the target is also fine if the booted system can access it.
Missing or changed metadata fails verification.

## Inputs and trust

A plan binds:

- a UUID
- the exact release commit and stable tag
- the externally provided SHA-256 of `SHA256SUMS`
- the intended by-id disk and serial
- the complete authenticated inventory identity
- the backup decision
- a staging and journal location outside the target disk

A signed release must be checked with `scripts/verify-release.sh` using an
external pinned trust anchor, expected tag, SHA, profile, architecture, and
inventory.

Legacy digest-only mode is not an automatic fallback.

The controller must reject:

- missing or ambiguous identity
- a different authenticated release
- a staging or journal device that cannot be shown physically separate from the
  target

Use `install/inventory.sh check-staging` for both folders. Do not guess from a
path prefix or filesystem size.

Backup approval must be explicit and specific to the operation. It is not
implied by a repository or a plan.

A read-only plan prints actions, identity, and missing evidence. It does not:

- create a state folder or lock
- contact a target
- request secrets
- authorize formatting
- imply success

Status validates and reports the journal without replaying it. Invalid or
unsupported arguments fail without effects.

## Durable state and authority

Use a versioned, strictly validated journal with:

- an operation UUID
- an immutable plan binding
- phase
- phase result
- UTC time

The journal contains no credentials. The folder and files must be
owner-controlled and restricted. Reject symlinks and unsafe permissions.

Hold an exclusive lock on the operation before changing it. Write each
transition to a temporary file in the same folder, flush it, rename it
atomically, and flush the folder.

A journal proves what the controller did before. It does not prove the current
disk, mount, release, network, or boot state. Revalidate all relevant
postconditions on every resume, including the release digest and identity.

Before any destructive installer action, durably record that preparation has
started.

Approval must be:

- explicit
- fresh
- bound to the operation UUID, serial, and release digest

The existing interactive `ERASE SERIAL` confirmation is still required. The
controller must not bypass it with an implicit answer.

An interrupted or failed preparation is an unknown disk state. Inspect and
report it. Never retry preparation on `--resume`.

A new destructive attempt needs fresh operation-specific approval and fresh
preflight. Once a later phase starts, automatic formatting is forbidden.

If interruption happens during authorization, before preparation starts, a new
explicit `--prepare` repeats preflight and asks for fresh approval. `--resume`
does not grant or reuse authorization.

## State transitions and evidence

1. **Plan:** validate the bound inputs, backup approval, and external staging.
2. **Release:** run the signed verifier and `install.sh --check-bundle`. Bind
   the authenticated sidecar identity and release metadata to the plan.
3. **Preflight:** run `install.sh --preflight` immediately before preparing an
   unmounted disk. It checks UEFI live media, mounts, swap, holders, target
   identity, staging, and the protected Vault. Recheck after any interruption.
4. **Authorization:** record explicit approval for this operation, serial, and
   release digest. Do not reuse a previous approval from the journal.
5. **Prepare:** run `install.sh --prepare-disk` only after all earlier checks.
   It keeps its own interactive confirmation and repeated checks. Verify GPT,
   exact distinct root and ESP UUIDs, and target parentage. Recheck the
   protected Vault. Record success only after those checks.
6. **Mount:** inspect current mountpoints and ancestry before mounting. Reject
   unrelated or extra mounts, and never replace them. Verify that root and ESP
   are the exact intended filesystems at their roots, and that Vault is
   unchanged and mounted only if needed. On resume, verify state again instead
   of replaying a mount. A mounted disk cannot pass the earlier unmounted
   preflight. Use the existing `check-mounted-disk`, Vault, and mount identity
   checks here.
7. **Install:** run `install.sh --install-mounted`. It rechecks the target,
   Vault, closure completeness, source checkout, and bootloader installation.
   Verify every registered closure path against the target store database.
   Require an exact, unambiguous `init` boot option. Recheck these
   postconditions on resume. Never assume that a partial import or a journal
   entry proves installation completed.
8. **Reboot and reconnect:** stop for the owner-approved reboot policy. A
   remote path needs a pre-established expected SSH host key, strict host
   verification, and a bounded reconnect. A timeout or mismatch stops with a
   recovery action.
9. **Verify:** run `install.sh --verify` on the booted target. Check required
   service failures and connectivity for the profile. Missing evidence is
   failure or unknown, never PASS.
10. **Handoff:** report the verified base release and the pending workstation
    and first-boot steps. No later phase may format the disk.

Any journal, release, identity, or hardware mismatch fails closed.

Recovery from a partial mount or install needs reinspection, not cleanup of
unrelated mounts. Keep the existing `--repair-boot` interface independent and
available.

## D04 acceptance evidence

D04 ran on isolated disposable VM disks and synthetic fixtures only.

It covered:

- interruption on both sides of transitions
- disk authorization and repeated apply/resume
- a partially prepared disk and already-correct partitions
- wrong disk
- changed release
- corrupt journal
- duplicate UUID
- extra mount
- full disk
- SSH host mismatch
- reconnect timeout

A failed post-format phase could not cause a second format. The Vault sentinel
survived both attachment orders.

The existing storage and install VM tests, orchestration tests, and release
validation gate all passed. Exact commands, exit codes, cache reuse, and missing
owner inputs are in the [archived ledger](../archive/STATUS-2026-12-10.md).

No fixture result authorizes a physical install.

Still missing:

- the actual D03 recovery ISO
- actual release-builder publication
- separate-controller networking
- production trust and enrollment
- owner-operated hardware acceptance
