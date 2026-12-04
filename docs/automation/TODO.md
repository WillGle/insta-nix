# Remaining work after D04

Status: D04 passed disposable-VM acceptance on 2026-12-03 UTC.

Hard rule for this goal and future repository changes: keep solutions simple;
reuse existing interfaces and avoid unnecessary components or complexity.

This is the single TODO for the work left before the full lifecycle is
production-ready. It records required work and acceptance evidence. It does
**not** authorize destructive operations, deployment, reboot, production
enrollment, or secret access.

Resolve owner inputs from the [owner decisions in
`STATUS.md`](./STATUS.md#owner-decisions). Do not guess missing identities,
credentials, trust anchors, or policy approvals. Test destructive behavior only
on disposable virtual disks.

## Execution roadmap and navigation

**Delegation for this goal:** OpenCode CLI DeepSeek (`opencode-go/deepseek-v4.1-flash#max`)
owns at least 90% of the remaining work, including implementation, debugging,
tests and evidence. Astra coordinates assignments and reviews completed major
milestones. Up to 20 DeepSeek sessions may run concurrently. Each writable
file has one owner. While a worker owns the whole checkout, additional workers
may only review isolated read-only snapshots. Split write ownership explicitly
before assigning another editor. One designated worker integrates shared files
such as `flake.nix`, CI workflows, TODO and STATUS.

**Assignment contract:** each assignment names one observable outcome, its
allowed files, one acceptance check and a stop condition. The worker returns
evidence or a blocker before receiving another assignment.

**Goal:** close the 28 open work items in sections 1–9 and prove the 13
completion criteria below. Counts are a snapshot from 2026-12-04, not a
second checklist. A single item may include several requirements. Do not
check it off until all of them have evidence.

**Working rules:** the owner approved `/etc/nixos` and confirmed its current
changes belong to this goal. Preserve staged, unstaged and untracked work.
Keep solutions simple and use the existing interfaces. Batch related edits,
then run the relevant check once; repeat only after a fix or new change. Never
commit, publish, activate, reboot the host, read real secrets or format real
disks without the applicable authorization. Do not recreate `goal.md`.

**Start or resume:** read `AGENTS.md`, this roadmap and the newest entries at
the top of `STATUS.md`. Run `git status --short` and `git diff --check`; do not
clean or reset. If a command session is live, poll that exact session. If its
handle is unavailable, inspect the recorded result file or Nix build output
before retrying. Record failures and actual scope, not only successful output.
An existing PASS on a dirty tree is useful development evidence, not evidence
for a clean release revision. `nix flake check` evaluates VM package outputs;
it does not by itself execute those VM packages.

**Current starting point:** D05, E01–E03, F01 and F02 have partial
implementations and fixture evidence. The recovery ISO fixture boots in UEFI
and checks SSH and a sentinel, but the orchestration fixture in
`tests/orchestration-e2e.nix` uses a marker ISO and a hand-built release.
`install/prepare-release.sh` is the actual release builder. The E02 disconnect
fixture uses loopback SSH and mocks Vault, GC-root and boot-entry checks.
Hosted CI, production enrollment and owner physical acceptance are open.
Read the newest `STATUS.md` entry for changes made after this snapshot.

### Work sequence

1. **Finish F01 and the current builder change (section 8).** Inspect
   `scripts/insta-nix`, `install/data.sh`, `docs/automation/CLI.md` and
   `tests/shell/insta-nix.bats`. Check every command's invalid arguments,
   read-only default, `--apply` path and exit propagation, including real
   packaged entrypoints on laptop and laptop-base. Verify `status --json` is
   parseable and reports failures. Keep deployment-dependent claims open until
   E02 is proven. For `install/prepare-release.sh`, exercise complete and
   incomplete report handling with `tests/shell/install.bats` and the existing
   orchestration report checks. A builder fixture that stops at a mocked Nix
   command does not prove a full release build.

2. **Close D05's independent gaps (section 1).** Follow the packaged
   `modules/system/first-boot.nix` entrypoints and `install/first_boot_*.py`.
   Compare each checkbox against `tests/first-boot-vm.nix` and the first-boot
   fixture tests; fill missing cases in those existing fixtures. Verify retries,
   ownership, restore conflicts, task markers and unavailable external
   services. Use `nix build --no-link .#first-boot-vm` after the batch. Actual
   secret enrollment, approved manifests, live Vault and owner-approved restore
   remain separate production evidence. Integrate E02 only after step 4.

3. **Complete D04/F02 integration (sections 2 and 9).** Reuse
   `tests/recovery-iso-test.sh`, `tests/orchestration-e2e.nix`,
   `tests/remote-install-e2e.nix` and the real builder rather than replacing
   their checks with a marker. Add the requested `tests/lifecycle-e2e.nix`,
   flake output and CI job when they exercise the combined path. In disposable
   VMs use distinct virtual OS, Vault and staging disks; test both disk
   attachment orders, pinned host identity, permitted and rejected SSH,
   interruption/resume and sentinel survival. The builder requires a clean
   fixture Git revision, fixture controller key, a passing fixture report and
   staging on a different block device from the fixture target. Create signing
   keys inside the fixture, never in the Nix store. Boot the actual recovery
   profile ISO and verify the builder's actual output on the target. Exercise
   tampering, wrong serial, protected disk, duplicate UUID and mounted/swap
   targets before destructive calls. Record separately any remaining mocks,
   loopback connections, fixture profiles or untested real hardware. Do not
   mark this complete merely because individual fixtures pass.

4. **Finish E02 then E03 (sections 6–7).** Trace
   `install/deployment_*.py`, `modules/system/deployment-watchdog.nix`,
   `tests/deployment-rollback-vm.nix`, `scripts/doctor.sh` and
   `docs/automation/KNOWN-GOOD-RETENTION.md`. Use the existing journal and
   watchdog. Test actual controller-to-target SSH loss, bounded expiry,
   health failure, concurrent operations and verified rollback in a UEFI VM
   with a usable previous boot entry. Keep user data and Vault sentinel
   unchanged. Replace fixture mocks only where the VM can exercise the real
   checks; state remaining mocks explicitly. Implement approved known-good GC
   root creation/rotation and separate signed-artifact retention without
   disabling GC. Complete drift, theme retention, failed-unit and offline
   alert cases using existing doctor and maintenance fixtures. Production
   controller, retention paths and alert destination require owner policy.

5. **Finish E01 and production prerequisites (sections 4–5).** Inspect
   `.github/workflows/dependency-updates.yml`,
   `scripts/prepare-update-candidate.sh`, `scripts/create-update-pr.sh` and
   their fixtures. Validate one-input lockfile-only candidates, follows,
   duplicate/concurrency handling and failure/permission cases. A local mock
   does not prove a token-created PR triggers hosted CI; obtain evidence from
   an authorized hosted run without auto-merge or deployment. Resolve owner
   inputs O01, O02, O03, O06, O07, O08, O09 and O10 in `STATUS.md`; O04 and
   O05 are already decided. In particular, the selected NAS is not yet online
   and needs its address, identity and independent recovery credentials.
   Enroll backup, signing/trust, external artifact retention and recovery media
   only after the necessary information and action authorization exist.

6. **Run the complete lifecycle and reconcile evidence (section 9).** Extend
   the combined fixture to cover first boot and repeat, network retry,
   synthetic secrets, apps/tools, SQLite WAL backup, integrity check, staged
   restore and collision, broken deployment, rollback and sentinel checks.
   Record actual commands, outputs, revision, artifacts and fixture limits in
   `STATUS.md`. Finish installation, backup, upgrade and recovery runbooks for
   the scenarios listed in section 9. Reconcile each checkbox individually.

7. **Final release and physical gates (completion criteria).** Run
   `./scripts/validate.sh`, the affected named VM packages, and
   `scripts/validate-release.sh --results PATH`. Inspect the JSON for every
   required check and both profiles. Obtain a clean, immutable revision and
   matching hosted CI evidence through the owner's release workflow; do not
   infer permission to commit or promote. Bind the signed manifest and stable
   tag to that revision and retain a known-good artifact outside the laptop.
   Owner performs the documented physical acceptance. Record any unperformed
   destructive reinstall as NOT RUN. Only then audit all 13 criteria below
   against direct evidence and mark the goal complete.

### Completion-criteria evidence map

In the order listed below, the 13 criteria depend on: (1) step 7 release and
external artifact; (2) steps 3 and 7 inventory and sentinel; (3) steps 3 and
7 recovery ISO and pinned SSH; (4) step 3 interruption/resume and boot;
(5) steps 2 and 6 workstation and idempotence; (6) steps 2 and 5 secret
enrollment/recovery; (7) steps 5–6 enrolled backup and restore; (8) step 5
validated hosted update candidates; (9) step 4 approved deployment and
retention; (10) step 1 CLI acceptance; (11) step 7 exact-revision CI and VMs;
(12) step 7 owner physical record; (13) `STATUS.md` evidence for each gate.
Partial evidence for a constituent check must not close the whole criterion.

## 1. D05 — First boot provisioning and staged restore (next task)

- [x] Add versioned, atomic, retryable first-boot state to the existing
      profiles. Use systemd units and the implemented B02/B03/C01/C04
      interfaces. Do not use one large activation script.
- [x] Use a completion marker per task or manifest. Never mark a failed or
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
- [x] Test a fresh VM user, repeated boot, failed network then retry, missing
      credentials, absent Vault, missing snapshot, destination conflict,
      partial restore, wrong ownership, already-provisioned state, and a success
      marker that is never set early. See the D05 continuation in `STATUS.md`.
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
- [x] Record evidence from a clean commit so the release report no longer says
      `commit: dirty-or-unavailable`. See the D04 clean full release gate record
      in `STATUS.md`.
- [x] Rerun the full release gate and update the D04 acceptance record after
      these changes. See the D04 clean full release gate record in `STATUS.md`.

## 3. D02 verifier defect

- [x] Make `scripts/verify-release.sh` reject validation reports that omit any
      required check. Signed synthetic regression fixtures cover missing,
      duplicated and downgraded checks, missing profiles, and mismatched
      signed versus external reports. See `STATUS.md` for validation evidence.

## 4. Production operations and publication

- [ ] Resolve the pending owner inputs in `STATUS.md`: O01, O02, O03, O06, O07,
      O08, O09, and O10. The selected NAS for O03 needs an address, identity,
      and independent recovery credentials. O04 and O05 are already resolved.
- [ ] Complete production enrollment for C02–C04 backup, application snapshots,
      retention, integrity checks, and staged restore drills.
- [x] Reconcile the C04 restore-drill schedule with the approved O04 tier-B
      policy of quarterly drills. Production enrollment remains pending.
- [ ] Set up hosted CI for the exact promoted revision. Historical local
      validation does not prove the current release revision.
- [ ] Complete D02/D03 production publication and recovery-media enrollment,
      including a known-good artifact retained outside the laptop.

## 5. E01 — Automated dependency update candidates

- [x] Add a scheduled or manually triggered update workflow, weekly by default.
      Cover `nixpkgs`, `nixpkgs-unstable`, `home-manager`, and `rofi-hub`.
      Include the required follows and compatibility constraints.
- [x] Prefer one input per candidate or pull request. Record old and new
      revisions. Change only the lockfile. Skip no-change updates. Avoid
      duplicate or concurrent jobs. Use least-privileged credentials.
- [ ] Run the A01 validation gate on every candidate. Make sure token-created
      pull requests actually trigger it. Do not auto-merge, deploy, or create a
      stable tag. Provide manual dispatch for urgent security fixes.
- [x] Test dry-run, no-change, failed-update, conflicting-candidate,
      failed-build, duplicate-PR, and permission paths. Do not create a real
      pull request without owner approval. Local mock fixtures cover these
      paths, including an existing remote candidate branch without an open PR;
      no real push or pull request was used.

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
- [x] Test successful deployment, a deliberately broken candidate, failed
      service or network, SSH disconnect, watchdog expiry, rollback
      verification, stale backup, corrupt artifact, missing known-good, and
      concurrent deployment. Confirm the previous boot entry remains usable.
      See the E02 acceptance matrix in `STATUS.md`.

## 7. E03 — Drift, retention, and operational monitoring

- [x] Extend the A02 doctor and existing maintenance modules. Compare the
      desired stable revision with the active and booted closure and Git state.
      Distinguish a pending reboot from unauthorized drift.
- [x] Compare approved Flatpak and external-tool manifests without deleting
      unmanaged extras. Monitor backup age, storage capacity, failed units, and
      optionally SMART or power state from a bounded timer. Do not duplicate
      Waybar polling. See the E03 bounded monitor execution record in
      `STATUS.md`.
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

- [x] Add a thin `insta-nix` CLI or packaged shell app over the implemented
      interfaces. Keep `Makefile`, `install.sh`, release, and backup interfaces
      usable. Do not reimplement Nix, Restic, or Flatpak.
- [x] Provide `status`, `doctor`, `inventory`, `check`, `build`, `release`,
      `install`, `deploy`, `rollback`, `update`, `backup`, `restore`, and
      `sync`. Plans and reads are the default. `--apply` is explicit. Status
      supports `--json`. Invalid options and subprocess failures return
      meaningful nonzero exits. See the F01 dispatcher acceptance record in
      `STATUS.md`.
- [x] Add no unnecessary background daemon or arbitrary shell-command input.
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
- [x] Run the disposable UEFI lifecycle scenario. Create a clean OS disk and a
      separate Vault with sentinel data in both attachment orders. Boot the
      actual recovery ISO. Verify authorized SSH and denied unauthorized
      access. See the F02 recovery ISO attachment-orders record in `STATUS.md`.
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
- [x] A real destructive reinstall is optional and separately approved.
      Otherwise label the physical end-to-end install `NOT RUN`.
      See the F02 optional destructive reinstall record in `STATUS.md`.
- [x] Write runbooks for normal deployment, failed deployment, blank SSD, lost
      key, unavailable Vault, failed backup, failed boot, and manual recovery.
      See the F02 runbook audit in `STATUS.md`.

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

### Handoff for the next session

Follow [Execution roadmap and navigation](#execution-roadmap-and-navigation).
The newest continuation at the top of `STATUS.md` overrides historical entries
when describing current test state.

- [`STATUS.md`](./STATUS.md) — authoritative task ledger, owner decisions, and
  evidence.
- [`INSTALL-ORCHESTRATION.md`](./INSTALL-ORCHESTRATION.md) — D04 contract and
  acceptance record.
- [`../README.md`](../README.md) — documentation index.
