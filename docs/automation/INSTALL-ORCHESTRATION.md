# Resumable installation controller: implementation contract

Status: D04 complete for disposable-VM acceptance (2026-12-03 UTC). The existing
`install.sh` commands remain the supported manual interface. The controller
exposes separate `--apply` (preflight only), `--prepare`, `--mount`, `--install`
and `--resume` phases, and the complete workflow has passed the disposable-VM
end-to-end tests in both attachment orders. It has not yet been exercised with
the actual D03 recovery ISO, an actual release-builder publication,
separate-controller networking, production trust/enrollment, or owner-operated
physical hardware. The controller does not initiate a reboot. These commands do
not authorize a physical installation; production use requires the owner's
inventory, trust, backup and SSH-host-identity decisions. Resume never formats a
disk.

`bash install/orchestrate.sh --plan` or `--dry-run` reports the phases without
changing state. Supplying the complete phase arguments to either command prints
a JSON plan with the exact release, target identity, trust pins and paths; it
does not inspect those paths or devices, verify the release, grant approval, or
create an operation UUID. Review its `pending` items before applying. For each
explicit phase, pass the same bound inputs shown by
`bash install/orchestrate.sh --apply --help`. The journal directory must already
exist on suitable external storage with mode `0700`. `--apply` creates a new
operation and runs preflight; review its operation ID with `--status` before
using `--prepare`. Preparation asks for approval tied to that ID, disk serial
and manifest digest, followed by the existing installer's serial confirmation.
`--mount` and `--install` each recheck the journal and relevant device state.
`--resume` inspects or reconciles verified state, may complete missing mounts,
and may retry an interrupted installation after revalidating the release and
mounts; it never invokes preparation. After an
owner-operated reboot, `--verify-boot` requires
`--confirm-rebooted OPERATION_UUID`, locally inspectable target and external
staging, and the bound known-hosts pin. It verifies the base over SSH and
reports handoff; it does not provision the workstation. Until that point, phase
commands return nonzero even on phase success and include the phase result in
their JSON output. A controller without local target-disk visibility is not yet
supported. The remote metadata directory must include the authenticated
`inventory.json` as well as `release` and `SHA256SUMS`; the SSH check pins the
inventory digest and verifies the booted disk and Vault on the SSH target itself.
It also requires the target checkout to be clean at the exact release commit
before using its verification scripts; Git and jq must be available on the
target. The `laptop-base` recovery profile includes both.
These files must be staged on the installed system before the owner-operated
reboot, using the paths bound to the operation. Supplying a metadata directory
on a filesystem independent of the target is also acceptable if the booted
system can access it; missing or changed metadata fails verification.

## Inputs and trust

A plan binds a UUID, the exact release commit and stable tag, the externally
provided SHA-256 of `SHA256SUMS`, the intended by-id disk and serial, the
complete authenticated inventory identity, the backup decision, and a staging
and journal location outside the target disk. A signed release must be checked
with `scripts/verify-release.sh` using an external pinned trust anchor, expected
tag, SHA, profile, architecture and inventory. The legacy digest-only mode is
not an automatic fallback. The controller must reject missing or ambiguous
identity, a different authenticated release, or a staging/journal device that
cannot be shown physically separate from the target. Use
`install/inventory.sh check-staging` for both directories, not path-prefix or
filesystem-size guesses. Backup approval must be explicit and specific to the
operation; it is not implied by the presence of a repository or a plan.

A read-only plan prints actions, identity and missing evidence. It does not
create a state directory or lock, contact a target, request secrets, authorize
formatting or imply success. Status validates and reports the journal without
replaying it. Invalid or unsupported arguments fail without effects.

## Durable state and authority

Use a versioned, strictly validated journal with an operation UUID, immutable
plan binding, phase, phase result and UTC time. Journal data contains no
credentials. The journal directory and files must be owner-controlled and
restricted; reject symlinks and unsafe permissions. Acquire an exclusive lock
on the operation before modifying it. Write each transition to a temporary file
in the same directory, flush and atomically rename it, and flush the directory.
A journal is evidence of the controller's previous action, never proof of the
current disk, mount, release, network or boot state. Revalidate all relevant
postconditions on every resume, including release digest and identity.

Before invoking the installer for any destructive action, durably record that
preparation has started. Approval must be explicit, fresh and bound to the
operation UUID, serial and release digest. The existing interactive `ERASE
SERIAL` confirmation remains required; the controller must not bypass it by
supplying an implicit answer. An interrupted or failed preparation is an
unknown disk state. Inspect and report it; never retry preparation on `--resume`.
A new destructive attempt requires fresh operation-specific approval and fresh
preflight. Once a later phase has begun, automatic formatting is forbidden.
If interruption occurs during authorization before preparation starts, a new
explicit `--prepare` repeats preflight and asks for fresh approval; `--resume`
does not grant or reuse authorization.

## State transitions and evidence

1. **Plan:** validate the bound inputs, backup approval and external staging.
2. **Release:** invoke the signed verifier and `install.sh --check-bundle`;
   bind the authenticated sidecar identity and release metadata to the plan.
3. **Preflight:** invoke `install.sh --preflight` immediately before preparing
   an unmounted disk. It checks UEFI live media, mounts, swap, holders, target
   identity, staging and the protected Vault. Recheck after any interruption.
4. **Authorization:** record explicit approval for this operation, serial and
   release digest; do not confuse it with a journal's previous approval.
5. **Prepare:** invoke the existing `install.sh --prepare-disk` only after all
   preceding checks; it retains its own interactive confirmation and repeated
   checks. Verify GPT, exact distinct root/ESP UUIDs and target parentage, and
   reverify the protected Vault. Record success only after those checks.
6. **Mount:** independently inspect current mountpoints and ancestry before
   mounting. Reject unrelated or extra mounts and never replace them. Verify
   root and ESP are the exact intended filesystems mounted at their roots, and
   Vault is unchanged and mounted only if required. On resume verify state
   afresh instead of replaying a mount. A mounted disk cannot pass the earlier
   unmounted preflight; use the existing `check-mounted-disk`, Vault and mount
   identity checks here instead.
7. **Install:** invoke `install.sh --install-mounted`; it rechecks target and
   Vault, closure completeness, source checkout and bootloader installation.
   Verify the contents of every registered closure path against the target
   store database and require an exact, unambiguous `init` boot option. Verify
   these postconditions again on resume. Never assume a partially
   imported closure or a journal transition proves installation completed.
8. **Reboot/reconnect:** stop for owner-approved reboot policy. A remote path
   requires a pre-established expected SSH host key, strict host verification
   and bounded reconnect; timeout or mismatch stops with a recovery action.
9. **Verify:** call the existing `install.sh --verify` on the booted target and
   check required service failures and connectivity appropriate to the profile.
   Missing evidence is failure/unknown, never PASS.
10. **Handoff:** report the verified base release and pending workstation/first
    boot steps. No subsequent phase may format the disk.

Any journal, release, identity or hardware mismatch fails closed. Recovery from
partial mount or install requires reinspection, not cleanup of unrelated
mounts. Keep the existing `--repair-boot` interface independent and available.

## D04 acceptance evidence

D04 acceptance was run on isolated disposable VM disks and synthetic fixtures
only. It covered interruption on both sides of transitions; disk authorization
and repeated apply/resume; a partially prepared disk and already-correct
partitions; wrong disk, changed release, corrupt journal, duplicate UUID, extra
mount and full disk; SSH host mismatch and reconnect timeout. A failed
post-format phase could not cause a second format, and the Vault sentinel
survived both attachment orders. The existing storage and install VM tests, the
orchestration tests and the release validation gate all passed. Exact commands,
exit codes, cache reuse and missing owner inputs are recorded in `STATUS.md`.

No fixture result authorizes a physical installation. The remaining owner and
integration inputs are the actual D03 recovery ISO, actual release-builder
publication, separate-controller networking, production trust/enrollment and
owner-operated hardware acceptance.
