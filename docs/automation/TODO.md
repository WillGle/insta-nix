# Remaining work after D04

Status: D04 passed disposable-VM acceptance on 2026-12-03 UTC.

This is the single TODO for the work left before the full lifecycle is
production-ready. It records required work and acceptance evidence. It does
**not** authorize destructive operations, deployment, reboot, production
enrollment, or secret access.

Resolve owner inputs from the [owner decisions in
`STATUS.md`](./STATUS.md#owner-decisions). Do not guess missing identities,
credentials, trust anchors, or policy approvals. Test destructive behavior only
on disposable virtual disks.

## 1. D05 — First boot provisioning and staged restore (next task)

- [ ] Add versioned, atomic, retryable first-boot state to the existing
      profiles. Use systemd units and the implemented B02/B03/C01/C04
      interfaces. Do not use one large activation script.
- [ ] Use a completion marker per task or manifest. Never mark a failed or
      partial operation done.
- [ ] Verify the base, enroll secrets, verify Vault, deploy the approved
      generation, reconcile approved apps and tools in the correct user or
      system scope, stage and verify the selected restore, validate restored
      database and file integrity, present the owner-reviewed mapping and
      conflict plan, apply only approved paths with correct ownership, and run
      acceptance checks.
- [ ] Use the E02 controller when it is available. Otherwise use an
      owner-approved deployment method.
- [ ] Keep the bootstrap OS usable when external services are unavailable. Do
      not overwrite existing files, auto-restore credentials without explicit
      enrollment, or download models without B04 approval.
- [ ] Use documented service and application restore ordering. Report
      interactive login, OAuth, and MFA steps as pending owner actions. Do not
      bypass them.
- [ ] Test a fresh VM user, repeated boot, failed network then retry, missing
      credentials, absent Vault, missing snapshot, destination conflict,
      partial restore, wrong ownership, already-provisioned state, and a success
      marker that is never set early.
- [ ] Acceptance: first boot converges safely and idempotently. Recoverable data
      is staged and verified before any approved restore.

## 2. D04 production hardening

- [ ] Run both attachment-order installation E2E scenarios with the actual D03
      recovery ISO, the actual release-builder output, and strict
      controller-to-target SSH and reconnect.
- [ ] Complete production trust and enrollment: trust anchor, signing key, SSH
      host identity, and approved operator account.
- [ ] Support the intended separate-controller networking path. Document the
      controller-without-local-target-disk limitation.
- [ ] Get owner-operated physical install, reboot, SSH reconnect, and
      Vault-sentinel acceptance.
- [ ] Record evidence from a clean commit so the release report no longer says
      `commit: dirty-or-unavailable`.
- [ ] Rerun the full release gate and update the D04 acceptance record after
      these changes.

## 3. D02 verifier defect

- [ ] Make `scripts/verify-release.sh` reject validation reports that omit any
      required check. Add a regression fixture for the missing-check case.
      D04's own report validation is strict, but this standalone verifier issue
      is still open.

## 4. Production operations and publication

- [ ] Resolve the pending owner inputs in `STATUS.md`: O01, O02, O03, O06, O07,
      O08, O09, and O10. The selected NAS for O03 needs an address, identity,
      and independent recovery credentials. O04 and O05 are already resolved.
- [ ] Complete production enrollment for C02–C04 backup, application snapshots,
      retention, integrity checks, and staged restore drills.
- [ ] Reconcile the C04 restore-drill schedule with the approved O04 tier-B
      policy of quarterly drills. Replace the older monthly default before
      production.
- [ ] Set up hosted CI for the exact promoted revision. Historical local
      validation does not prove the current release revision.
- [ ] Complete D02/D03 production publication and recovery-media enrollment,
      including a known-good artifact retained outside the laptop.

## 5. E01 — Automated dependency update candidates

- [ ] Add a scheduled or manually triggered update workflow, weekly by default.
      Cover `nixpkgs`, `nixpkgs-unstable`, `home-manager`, and `rofi-hub`.
      Include the required follows and compatibility constraints.
- [ ] Prefer one input per candidate or pull request. Record old and new
      revisions. Change only the lockfile. Skip no-change updates. Avoid
      duplicate or concurrent jobs. Use least-privileged credentials.
- [ ] Run the A01 validation gate on every candidate. Make sure token-created
      pull requests actually trigger it. Do not auto-merge, deploy, or create a
      stable tag. Provide manual dispatch for urgent security fixes.
- [ ] Test dry-run, no-change, failed-update, conflicting-candidate,
      failed-build, duplicate-PR, and permission paths. Do not create a real
      pull request without owner approval.

## 6. E02 — Controlled deployment and rollback

- [ ] Add a deployment wrapper with explicit `--plan`, `--apply`, `--status`,
      and `--rollback` behavior. Consume only an approved immutable release or
      tag and a verified closure. Never deploy mutable `main` or a dirty
      checkout.
- [ ] Before activation, verify signature and digest, host identity, approved
      change, known-good generation and GC protection, backup freshness, free
      space, and the recovery plan. Show the closure diff before applying.
- [ ] Require approval for activation. For remote deployment, use a rollback
      watchdog that survives SSH loss with durable state and a bounded timer.
      Run critical health checks. Report optional checks as `UNKNOWN`.
- [ ] On failure, perform only the preauthorized rollback to the known-good
      system. Verify it and alert the owner. Never roll back databases, user
      data, firmware, or snapshots as a side effect.
- [ ] Test successful deployment, a deliberately broken candidate, failed
      service or network, SSH disconnect, watchdog expiry, rollback
      verification, stale backup, corrupt artifact, missing known-good, and
      concurrent deployment. Confirm the previous boot entry remains usable.

## 7. E03 — Drift, retention, and operational monitoring

- [ ] Extend the A02 doctor and existing maintenance modules. Compare the
      desired stable revision with the active and booted closure and Git state.
      Distinguish a pending reboot from unauthorized drift.
- [ ] Compare approved Flatpak and external-tool manifests without deleting
      unmanaged extras. Monitor backup age, storage capacity, failed units, and
      optionally SMART or power state from a bounded timer. Do not duplicate
      Waybar polling.
- [ ] Protect the known-good generation and release artifacts from the existing
      weekly GC with an explicit approved GC root and retention plan. Do not
      disable GC globally. Test protection only on fixtures or VMs.
- [ ] Retain the current and previous known-good theme generation with safe
      symlink handling and locking. Document `minimal` label mounts as
      manual-only unless the owner approves a separate provisioning contract.
      Retire stale docs or the unused Disko entrypoint only after proving no
      supported callers remain.
- [ ] Test correct, dirty, and pending-reboot states, missing backup, failed
      unit, app drift, missing or reused generation, GC protection, invalid
      theme symlink, and offline alerting. Do not automatically correct live
      state.

## 8. F01 — Unified CLI

- [ ] Add a thin `insta-nix` CLI or packaged shell app over the implemented
      interfaces. Keep `Makefile`, `install.sh`, release, and backup interfaces
      usable. Do not reimplement Nix, Restic, or Flatpak.
- [ ] Provide `status`, `doctor`, `inventory`, `check`, `build`, `release`,
      `install`, `deploy`, `rollback`, `update`, `backup`, `restore`, and
      `sync`. Plans and reads are the default. `--apply` is explicit. Status
      supports `--json`. Invalid options and subprocess failures return
      meaningful nonzero exits.
- [ ] Add no unnecessary background daemon or arbitrary shell-command input.
      Test help, unknown command, missing argument, dispatch, exit propagation,
      no mutation by default, and mocked privileged actions. Package it on both
      profiles as appropriate.

## 9. F02 — Full lifecycle acceptance and runbooks

- [ ] Add `tests/lifecycle-e2e.nix`, flake output, CI coverage,
      `docs/automation/RUNBOOK.md`, and installation, backup, upgrade, and
      recovery guides. Reuse existing tests. Exercise the actual recovery ISO
      and release-preparation path where claimed, or separate synthetic and
      real coverage with explicit evidence. Keep fixture packages and data
      minimal.
- [ ] Run the disposable UEFI lifecycle scenario. Create a clean OS disk and a
      separate Vault with sentinel data in both attachment orders. Boot the
      actual recovery ISO. Verify authorized SSH and denied unauthorized
      access.
- [ ] Build a signed fixture release with the actual release builder and verify
      it on the target. A tampered release, wrong serial, protected disk,
      duplicate UUID, and mounted or swap target must all fail before
      destructive commands.
- [ ] Provision, install, reboot, and resume after interruptions without
      reformatting. Verify the base and the Vault sentinel. Deploy a
      workstation-equivalent fixture, enroll synthetic secrets, reconcile
      fixture apps and tools, retry a network failure, run toolchain checks and
      the doctor, and rerun provisioning without duplicates or overwrites.
- [ ] Back up synthetic user and application data, including a SQLite WAL
      fixture. Verify it, restore to staging, and compare. Cover missing or
      corrupt backup, restore collision, and stale status. Prove live data is
      untouched until an approved restore.
- [ ] Deploy a deliberately broken candidate. Observe the health failure.
      Verify rollback to the known-good generation after reboot. Confirm user
      data and the Vault sentinel are unchanged.
- [ ] Export redacted evidence. Run all required checks, both locked laptop
      builds, the existing VM tests, and A01 release validation.
- [ ] Owner physical acceptance: verify the real disk inventory and root, boot,
      and Vault UUIDs. Back up to external storage and restore a sample. Boot
      the approved recovery ISO without formatting. Verify SSH identity and
      reconnect, the toolchain and native apps, suspend and resume, Bluetooth,
      external monitor hotplug, GPU and VAAPI recording, power profiles, theme
      switch and rollback, failed units, and the known-good boot entry.
- [ ] A real destructive reinstall is optional and separately approved.
      Otherwise label the physical end-to-end install `NOT RUN`.
- [ ] Write runbooks for normal deployment, failed deployment, blank SSD, lost
      key, unavailable Vault, failed backup, failed boot, and manual recovery.

## Completion criteria

The project is complete only when every gate below is met. A task-level `DONE`
label does not satisfy these gates.

- [ ] The stable tag and release manifest resolve to the same validated
      immutable commit. The known-good artifact is retained outside the laptop.
- [ ] Approved host inventory prevents wrong-disk writes independent of
      enumeration order. The protected Vault sentinel survives the VM tests.
- [ ] The recovery ISO boots in a UEFI VM, supports verified SSH, and does not
      format anything automatically.
- [ ] The install orchestrator resumes interrupted operations without
      destructive retries. A fresh VM boots the expected closure.
- [ ] The workstation closure builds. First boot reconciles approved app
      manifests idempotently. External failures are visible and do not block
      base boot.
- [ ] Secrets are recoverable through approved enrollment without plaintext in
      Git, the Nix store, artifacts, or logs.
- [ ] Scheduled backup uses external enrolled storage, consistency hooks, and
      approved retention. Integrity and staged restore are tested.
- [ ] Dependency updates produce validated candidates, not automatic
      unreviewed switches.
- [ ] Approved deployment has a tested health gate, known-good retention, and
      rollback. Data-rollback limits are documented.
- [ ] The unified CLI exposes read-only status, plans, explicit apply, and
      meaningful exit codes.
- [ ] Required CI and VM gates pass for the exact promoted revision with no
      bypassed tests.
- [ ] Owner physical acceptance and production enrollment status are recorded.
      Any untested physical reinstall is explicitly identified.
- [ ] Evidence for every gate is in [`STATUS.md`](./STATUS.md) for the exact
      commit, with no required check silently skipped.

Human checkpoints remain legitimate: trust anchors and credentials, destructive
approval, release promotion, boot media and power, and external account
MFA/OAuth. Do not weaken security to claim full automation.

## References

- [`STATUS.md`](./STATUS.md) — authoritative task ledger, owner decisions, and
  evidence.
- [`INSTALL-ORCHESTRATION.md`](./INSTALL-ORCHESTRATION.md) — D04 contract and
  acceptance record.
- [`../README.md`](../README.md) — documentation index.
- `goal.md` — local task specification (intentionally untracked) and overall
  Definition of Done.
