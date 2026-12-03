# Consolidated remaining work after D04

Status: D04 passed disposable-VM acceptance on 2026-12-03 UTC. This is the
single TODO for the work that remains before the full lifecycle can be treated
as production-ready. It does not authorize destructive operations, deployment,
reboot, production enrollment, or secret access.

## 1. D05 - First boot provisioning and staged restore (next eligible task)

- [ ] Add versioned, atomic, retryable first-boot state to the existing
      profiles using systemd units and the implemented B02/B03/C01/C04
      interfaces rather than one large activation script.
- [ ] Verify the base, enroll secrets, verify the Vault, deploy the approved
      generation, reconcile approved applications/tools, stage and verify the
      selected restore, present the owner-reviewed conflict plan, and apply
      only approved paths with correct ownership.
- [ ] Keep the bootstrap OS usable when external services are unavailable. Do
      not overwrite existing files, auto-restore credentials without explicit
      enrollment, or download models without B04 approval.
- [ ] Cover fresh VM user, repeated boot, failed network followed by retry,
      missing credentials, absent Vault, missing snapshot, destination
      conflict, partial restore, wrong ownership, already-provisioned state,
      and a success marker that is never set early.
- [ ] Acceptance: first boot converges safely and idempotently; recoverable
      data is staged and verified before any approved restore.

## 2. D04 production hardening

- [ ] Run both attachment-order installation E2E scenarios with the actual D03
      recovery ISO and the actual release-builder output.
- [ ] Complete production trust and enrollment: trust anchor, signing key,
      SSH host identity, and approved operator account.
- [ ] Support the intended separate-controller networking path and document
      the controller-without-local-target-disk limitation.
- [ ] Obtain owner-operated physical install, reboot, SSH reconnect, and
      Vault-sentinel acceptance.
- [ ] Record evidence from a clean commit so the release report no longer says
      `commit: dirty-or-unavailable`.

## 3. D02 verifier defect

- [ ] Make `scripts/verify-release.sh` reject validation reports that omit any
      required check, and add a regression fixture for the missing-check case.
      D04's own report validation is strict; this standalone verifier issue is
      still open.

## 4. Production operations and publication

- [ ] Complete production enrollment for C02-C04 backup, application
      snapshots, retention, integrity checks, and staged restore drills.
- [ ] Establish hosted CI for the exact promoted revision; historical local
      validation does not prove the current release revision.
- [ ] Complete D02/D03 production publication and recovery-media enrollment.

## 5. Remaining task ledger (dependency order)

- [ ] **E01** - Automated dependency update candidates with validation and no
      automatic merge, deployment, or stable tag.
- [ ] **E02** - Controlled deployment and rollback with plan/apply/status/
      rollback semantics, health gates, durable journal, and tested recovery.
- [ ] **E03** - Drift, retention, and operational monitoring, including
      known-good generation protection and recovery-artifact retention.
- [ ] **F01** - Unified read-only-by-default CLI over the implemented
      interfaces, with consistent plans, explicit apply, and meaningful exit
      codes.
- [ ] **F02** - Full virtual lifecycle acceptance, actual recovery ISO and
      release-builder coverage, physical owner acceptance, and runbooks.

## Completion criteria

- [ ] All required validation commands return exit 0 for the exact promoted
      commit, with no silently skipped required checks.
- [ ] E2E uses actual release and recovery artifacts where claimed; synthetic
      fixtures are identified separately.
- [ ] Owner physical acceptance and production enrollment status are recorded,
      or explicitly marked NOT RUN.
- [ ] Evidence is updated in [`STATUS.md`](./STATUS.md) as each item completes.

## References

- [`STATUS.md`](./STATUS.md) - authoritative task ledger and evidence.
- [`INSTALL-ORCHESTRATION.md`](./INSTALL-ORCHESTRATION.md) - D04 contract and
  acceptance record.
- `goal.md` - local task specification (intentionally untracked) and overall
  Definition of Done.
