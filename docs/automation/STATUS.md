# Insta-Nix automation status

Single source of truth for lifecycle task evidence. Remaining work is
consolidated in [`TODO.md`](./TODO.md). Update this file after each task. Never
record secrets, credentials, private keys, full environment dumps, or
host-specific identifiers here.

## Clean local validation

- Commit `b05439e32b29b5b00c363de88f2e852a750586c8` passed
  `./scripts/validate.sh` on 2026-12-04 with a clean tree before and after. The
  gate ran all nine flake checks: formatting, statix, deadnix, shellcheck,
  shell tests, and the first-boot, deployment-contract, orchestration and
  update-candidate fixtures. Log: `/tmp/opencode/validate-final2.log`.
- Limits: this is the minimum local gate on a development commit, not the full
  release gate, VM execution, hosted CI or physical acceptance. The
  `validate-release.sh` gate, its VM checks and the owner gates remain open.

## D04 clean full release gate

- Scope: the clean-commit release report and full-gate rerun items only.
- Verification: commit `a4071ea336d29c66c853af9ca0309f1885e6106a` passed
  `./scripts/validate-release.sh --commit a4071ea336d29c66c853af9ca0309f1885e6106a
  --results /tmp/opencode/release-a4071ea.json` with exit 0. The JSON report has
  `overall: pass` and `commit: a4071ea...`; every required check passed:
  static validation, both laptop closures, all five KVM VM tests, runtime
  smoke, toolchain and Restic checks. Hardware owner acceptance is the only
  `not-run` optional check.
- The earlier run on `40a0cf0` exposed an `SC2015` shellcheck failure in the
  packaged CLI's update evidence-path validation. The fix is commit `a4071ea`;
  the full gate was then rerun on the clean tree.
- Limits: this closes only the clean-commit report and full-gate rerun items.
  Actual ISO plus release-builder installation E2E, production trust and
  enrollment, hosted CI, and owner physical acceptance remain open.

## E02 acceptance matrix

- Scope: the E02 acceptance-test checkbox only. The matrix below maps each
  named clause to executable evidence; the new missing-known-good case is
  `test_deployment_plan.py`.
- Evidence:
  - successful deployment: `tests/deployment-rollback-vm.nix` completes the
    healthy activation, health check and confirmation.
  - deliberately broken candidate: the same VM records rollback to the
    known-good system.
  - failed service or network: `test_deployment_health.py` checks a critical
    unit failure and a missing default route.
  - SSH disconnect: the rollback VM disconnects the client while activation
    continues, then requires watchdog rollback.
  - watchdog expiry: the rollback VM's short-deadline `expire` fixture.
  - rollback verification: the VM checks the active system equals the
    recorded known-good, user data is unchanged, and the state survives reboot.
  - stale backup: `test_deployment_checks.py` rejects an old, wrong-repository,
    failed or future backup status.
  - corrupt artifact: `test_first_boot_deployment.py` rejects a tampered
    release file; `test_orchestration_signed_release.py` rejects tampered
    signed metadata.
  - missing known-good: `test_deployment_plan.py` now asserts
    `known-good-closure` fails when the known-good store path does not verify.
  - concurrent deployment: `test_deployment_state.py` holds the private
    directory lock and requires atomic transitions to fail closed.
  - previous boot entry usable: `test_deployment_checks.py` verifies the
    definite boot entry; the VM reboots after rollback with data intact.
- Verification: `PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s
  tests -p 'test_deployment_*.py'` ran 29 tests successfully. This closes only
  the E02 test-matrix item.
- Limits: alert delivery, the complete activation race, immutable production
  release enrollment, and an owner-approved real deployment remain open. The
  VM uses loopback SSH and fixture closures.

## E03 bounded monitor execution

- Scope: the second E03 TODO item. Added `tests/monitor-vm.nix` and the
  `.#monitor-vm` flake output. The disposable VM enables the real
  `insta-nix-health-monitor.service` with a fixture minimal-profile policy,
  starts the unit, and requires a passing JSON report.
- Verification: `nix build --no-link --no-update-lock-file
  --no-write-lock-file .#monitor-vm` exited 0. The test asserts
  `TimeoutStartSec=2min`, the hourly timer, and the healthy report. It then
  injects a failed oneshot unit, asserts the monitor exits nonzero, resets the
  failure, and asserts the next run passes again. Log:
  `/tmp/opencode/monitor-vm-final.log`.
- Limits: disposable VM with a fixture fstab and minimal profile; no real
  backup, Vault, SMART, app drift, host activation or production monitoring was
  exercised. The doctor's backup/capacity/failed-unit/app-comparison fixtures
  remain the evidence for those checks.

## F02 optional destructive reinstall

- Scope: the F02 optional real-destructive-reinstall item only.
- Record: no real destructive reinstall was approved or performed; the
  physical end-to-end install is `NOT RUN`. This is the required alternative
  label for an unperformed physical install.
- Limits: documentation-only. No disk, hardware, boot, deployment, secret,
  enrollment, or external action was performed. Owner physical acceptance and
  all production gates remain open.

## F02 final runbook audit

- Scope: the final F02 runbooks checkbox only. `docs/automation/RUNBOOK.md`
  covers all eight named scenarios: normal deployment and failed deployment;
  blank or replacement SSD; lost key and unavailable Vault; failed backup or
  restore; failed boot and manual recovery.
- Changes: the lost-key scenario now links the credential recovery procedure in
  `SECRETS.md`, and the failed-backup scenario now links `BACKUP.md`. No other
  runbook content changed.
- Verification: one targeted local audit found 8/8 scenarios present and 8/8
  local links resolving (`STATUS.md`, `KNOWN-GOOD-RETENTION.md`,
  `../guides/INSTALL.md`, `SECRETS.md`, `FIRST-BOOT.md`,
  `RETENTION-AND-RESTORE.md` twice, and `BACKUP.md`); the runbook has no local
  heading anchors. Owner-action procedures were confirmed in the linked
  `STATUS.md` owner decisions, known-good retention plan, installation guide's
  **Recover an existing installation** section, first-boot restore ordering,
  retention/restore credential boundary, secrets blank-disk recovery, and
  backup CLI/recovery sections. `git diff --check` passed for the runbook.
- Limits: documentation audit only. No recovery command, disk operation,
  deployment, secret access, production enrollment or lifecycle acceptance was
  performed or claimed. The remaining F02 lifecycle and physical items stay
  open.

## F02 recovery ISO attachment orders

- Scope: the F02 actual recovery ISO attachment-order scenario only. Extended
  `tests/recovery-iso-test.sh` to create a blank 64 MiB synthetic OS image and a
  separate 16 MiB Vault sentinel image, each with a distinct virtio serial, and
  to attach them OS-first and Vault-first. Each order boots the recovery ISO
  built from the tracked recovery profile in disposable UEFI QEMU, verifies
  authorized recovery SSH and rejection of a separate unauthorized key, checks
  root/unauthenticated rejection and publickey-only policy, resolves both
  `/dev/disk/by-id/virtio-*` identities to the expected `/dev/vda`/`/dev/vdb`
  mapping with matching serials, and retains the offline boot variant. Both raw
  images are compared by SHA-256 before and after each network and offline boot.
  All images are new files under the test's unique TMPDIR work directory; no
  physical device is used.
- Verification: `TMPDIR=/var/tmp bash tests/recovery-iso-test.sh` exited 0.
  Log: `/var/tmp/f02-recovery-iso-attachment-orders.log`. Fixture ISO SHA-256:
  `a17ae314ceaaf9ed87fd5836d6c27fb1755895532ce8096f6290593c4f2d4b40`. The
  blank OS image
  (`3b6a07d0d404fab4e23b6d34bc6696a6a312dd92821332385e5af7c01c421351`) and
  Vault sentinel image
  (`12dc9ade2af095e39dbb8c558551f94536bfc21cf20f335224c672d06551508a`) were
  unchanged in both orders. OS-first mapped OS to `/dev/vda` and Vault to
  `/dev/vdb`; Vault-first swapped them. The synthetic marker scan,
  tool/preflight checks, and offline login checks passed for both orders.
- Limits: fixture recovery ISO with ephemeral generated keys and synthetic raw
  images; no install, reboot, signed release build, production enrollment,
  credential, physical disk, or owner acceptance was performed. This closes
  only the specified attachment-order scenario; the broader F02 lifecycle
  checklist and the remaining F02 items stay open.

## E03 desired-release drift

- Scope: the first E03 TODO item only. Doctor validates an owner-managed
  desired-release record (`schema`, 40-hex `revision`, NixOS system closure).
  `release-drift` fails when the active or requested closure differs from the
  desired closure, warns `reboot pending` when both match but the booted
  closure differs, and reports `unknown` for missing or invalid records or
  unavailable system paths. `checkout-drift` compares the desired revision with
  the checkout HEAD and reports a failure for a different revision or any
  tracked/untracked changes. The existing maintenance monitor executes this
  same bounded, read-only doctor report.
- Verification: `nix shell --inputs-from . nixpkgs#bats nixpkgs#jq -c env
  REPO_ROOT=/etc/nixos bats tests/shell/doctor.bats` passed all 18 fixture tests
  on the current dirty tree. The desired-release fixture uses a configurable
  mock HEAD and covers matching active/booted/requested closures, the
  pending-reboot warning, a clean checkout with a different valid HEAD failing
  `checkout-drift`, a dirty checkout failure, an active-closure drift failure
  and a malformed revision reported as unknown.
- Limits: the desired-release record is owner-managed and not authenticated by
  doctor; no record was provisioned and no host activation or reboot occurred.
  This closes only the first E03 checkbox. App-drift acceptance, live monitoring
  and known-good retention remain open.

## E01 scheduled/manual candidate workflow coverage

- Scope: the first two E01 TODO items. `.github/workflows/dependency-updates.yml`
  runs weekly (`17 3 * * 1`) on a schedule and can be dispatched manually for
  `all` or one of `nixpkgs`, `nixpkgs-unstable`, `home-manager` and `rofi-hub`;
  the matrix contains exactly those four inputs with `max-parallel: 1`.
- Follows: `scripts/check-update-candidate.py` requires the locked `home-manager`
  and `rofi-hub` nodes to keep `inputs.nixpkgs = ["nixpkgs"]`. Compatibility is
  constrained by rejecting lock-format/root, graph, unrelated-node, input
  configuration and locked-source changes, and by requiring immutable
  revisions. Candidate preparation also requires a clean checkout and a
  lockfile-only diff.
- Candidate scope and safety: `scripts/prepare-update-candidate.sh` accepts one
  selected input and requests an update of only that input;
  `scripts/check-update-candidate.py` then rejects any changed node other than
  the selected direct locked node and returns the old and new revisions plus a
  `changed` flag. The workflow copies those revisions to `GITHUB_OUTPUT`,
  uploads `candidate.json`, and puts both revisions in the PR body. Candidate
  preparation permits only a `flake.lock` worktree diff; after validation it
  requires the same lockfile digest with no staged or untracked files.
  `scripts/create-update-pr.sh` rechecks the lockfile and revisions against the
  base commit, stages only `flake.lock`, and creates a branch and PR for one
  input. No-change candidates do not run validation and skip upload and PR
  creation. The workflow uses concurrency group `dependency-update-candidates`
  without cancelling the running job, and the PR script skips when an open PR or
  remote branch already exists. The workflow `GITHUB_TOKEN` permission is
  limited to `contents: read`, checkout credentials are not persisted, and
  `DEPENDENCY_PR_TOKEN` is exposed only to the gated PR step;
  `DEPENDENCY-UPDATES.md` requires a repository-scoped token with contents and
  pull-request write permission only.
- Verification: `REPO_ROOT=/etc/nixos nix shell --inputs-from . nixpkgs#bats
  --command bats tests/shell/update-candidate.bats tests/shell/update-pr.bats`
  passed 3 tests on the current dirty tree. The fixtures cover no change,
  failed update, failed validation, changed during validation, dangling
  evidence symlink, duplicate PR, an existing conflicting remote branch without
  an open PR, denied API permission, stale main, dry run, unrelated untracked
  file and mismatched candidate revisions. The conflicting-branch case exits
  successfully with a skip before any push or PR creation. No network, hosted
  run, token, PR, push or live dependency update was used.
- Remaining: this closes the first two and the fourth E01 items. The third item
  remains open, including hosted proof that a token-created pull request
  triggers the normal A01/PR validation.

## D05 first-boot state foundation

- Scope: the first D05 TODO item only. `install/first_boot_state.py` uses
  schema 1, a private owner-only directory and lock, a temporary file with
  fsync and atomic replacement, and started/failed/complete task records with
  input digests and dependency invalidation. `install/first_boot_step.py`
  records completion only after a fresh postcondition check, and
  `install/first_boot_version.py` binds implementation bytes into task digests.
- Profile/module: `hosts/laptop/common.nix` imports
  `modules/system/first-boot.nix`, so both `laptop` and `laptop-base` expose
  `instaNix.firstBoot`. When explicitly enabled it creates separate oneshot
  units with `StateDirectory=insta-nix-first-boot` at mode 0700 and hourly
  retry timers; it remains disabled by default pending an approved base
  closure, C01 metadata and Vault inventory. Task-specific deployment,
  reconciliation, staging and restore remain explicit owner-invoked commands
  using the same state helpers.
- Verification: `PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s
  tests -p 'test_first_boot_*.py'` ran 72 tests successfully. `nix build
  --no-link --no-update-lock-file --no-write-lock-file
  .#checks.x86_64-linux.first-boot .#checks.x86_64-linux.first-boot-fixtures`
  exited 0; the fixture check ran the same 72 tests and the module check
  evaluated the enabled units and assertions. `nix eval` returned
  `{"base":true,"laptop":true}` for the first-boot option on both laptop
  profiles and `false` for `enable`, as intended. Recorded VM evidence remains
  applicable to this unchanged code: `first-boot-vm` passed through reboot,
  including a failed base service that did not hold `multi-user.target` and
  journal/restore persistence. The tree remains dirty, so this is development
  evidence rather than a clean-release result.
- Remaining: the end-to-end provisioning, owner-approved enrollment, live
  Vault/backup and production acceptance are covered by the later open D05
  items. No service was enabled and no real secrets, disks or host state
  changed.

## D05 completion markers and F01 update evidence paths

The first-boot runner records completion only after verifying the postcondition. All eight tests in test_first_boot_step.py passed, including interruption and lost evidence. The D05 marker item is closed. Both tests in tests/shell/insta-nix.bats passed, including update evidence path rejection before dispatch. The broader F01 CLI item remains open.

## E02 rollback-VM timeout fix

- Scope: `tests/deployment-rollback-vm.nix` only. The failing assertion was
  `wait_until_succeeds("grep -q 'health-check' ...", timeout=90)` after a
  transient SSH disconnect. `/tmp/opencode/rollback.log` showed the activation
  service taking about 152 s to reach `health-check` because the worker verifies
  the complete known-good and candidate closures; the fixture also gave that
  scenario a 120 s watchdog. The watchdog deadline therefore expired before a
  legitimate activation could complete, so the failure was a fixture timing
  contradiction, not a missing rollback transition.
- Change: the transient-disconnect scenario now uses a 300 s watchdog and waits
  up to 240 s for `health-check`. The separate 10 s `expire` fixture still
  covers short-deadline watchdog recovery, and the broken-candidate, confirmed
  deployment, disconnect, expiry and unchanged-data assertions remain. No
  production code, timeout in the test driver, flake, CI or other lane changed.
- Validation: `nix build --no-link --no-update-lock-file --no-write-lock-file
  -L .#deployment-rollback-vm > /tmp/opencode/e02-rollback-fix.log 2>&1` exited
  0. The test script ran 888.77 s. The disconnect scenario reached `health-check`
  at 359.9 s and the watchdog recorded `rolled-back` at 600.2 s; the final active
  system matched `/var/lib/e02-known` and `/var/lib/e02-user-data` remained
  `unchanged`.
- Remaining limits: the fixture still uses loopback SSH and mocks Vault, GC-root
  and boot-entry checks, and its bootloader hook is a no-op. It does not prove
  separate-controller SSH, UEFI boot, production deployment or physical
  acceptance. The aggregate `tests/lifecycle-e2e.nix` is a component-test gate,
  not a continuous lifecycle; the full release gate and hosted CI were not rerun
  for this focused change.

## D04 read-only SSH reconnect

The reconnect loop uses exponential backoff with equal jitter, an 8-second cap and a monotonic deadline. All seven focused unittest cases passed in the checkout, including generated deadline cases and a golden retry trace with simulated SSH and time. This evidence covers the reconnect function only.

## D05 current continuation

- Navigation: the execution roadmap in `TODO.md` maps all eight remaining
  work groups and the 13 completion criteria to implementation, tests,
  dependencies and owner inputs. Counts there are a dated snapshot. Read this
  newest continuation and check live sessions before following older entries.
- Restore ordering and owner actions, 2026-12-04: inspection only; no code or
  `FIRST-BOOT.md` change. The "Restore ordering and owner actions" section
  documents the manual order: verify base, disk and Vault plus separate C01
  enrollment; verify and stage the selected backup; stop the affected service;
  apply only reviewed paths with correct ownership and verify the data; then
  start services in dependency order and run application checks. Login, OAuth
  and MFA remain owner actions, and a failed step leaves the service stopped.
  `install/first_boot_status.py` reports `review-required` entries for
  application login, OAuth, MFA and application restore verification as
  `unknown-if-required` without creating state. The acceptance plan prints the
  contract's owner-action states, and `--apply` rejects any `pending` value
  before root or state work (`install/first_boot_acceptance_cli.py`). The
  existing VM fixture also asserts a pending MFA contract is refused and leaves
  acceptance pending (`tests/first-boot-vm.nix`), but was not rerun here.
  `PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s tests -p
  test_first_boot_acceptance.py` passed all 3 tests in 0.057 s. Gap: no
  first-boot code stops or starts services, enforces the documented dependency
  order, or tracks completion of those manual actions, as `FIRST-BOOT.md`
  states; the D05 checkbox remains open.
- Offline usability evidence, 2026-12-04: `tests/first-boot-vm.nix` now brings
  all non-loopback links down in the disposable VM, asserts no default route and
  a failed external TCP probe, runs the existing synthetic offline acceptance
  failure, then logs in over loopback SSH as the normal fixture user (uid 1500)
  with the synthetic test key and runs a command whose output is checked in the
  fixture home. Before that login, `insta-nix-first-boot-status` reported
  `liveVerification: not-run` and acceptance not complete; after the login it
  reported acceptance still not complete. The fixture then re-enables the links,
  waits for DHCP, and runs the existing offline retry, collision, acceptance and
  post-reboot checks. The acceptance command
  `nix build --no-link --no-update-lock-file --no-write-lock-file -L
  .#first-boot-vm` exited 0 (test script 92.32 s; log
  `/tmp/opencode/d05-offline-vm.log`). This is disposable-VM evidence with
  synthetic release/reconciliation inputs and loopback SSH, not a console
  login, production enrollment or complete D05 acceptance; the D05 checkbox
  remains open.
- Restore acceptance guard evidence, 2026-12-04:
  `tests/test_first_boot_acceptance.py::Acceptance::test_restore_acceptance_requires_verified_database_and_files_after_apply`
  exercises the actual acceptance CLI guard after a synthetic restore. The
  existing guard re-runs the reviewed plan and requires every restored mapping
  to remain available and match verified staging content and metadata before
  acceptance can complete. The test applies a SQLite database and regular file
  through the real copy helper, confirms acceptance completes, then corrupts
  the restored database and separately removes the restored file. Acceptance
  does not complete in either case and completes again only after each mapping
  is re-published and `restore-apply` is re-recorded. `PYTHONDONTWRITEBYTECODE=1
  python3 -m unittest discover -s tests -p test_first_boot_acceptance.py -v`
  ran all 3 tests successfully. This is synthetic evidence; it does not prove a
  live restore, application-level database correctness, or full D05 acceptance,
  which remains open.
- Missing-credential isolation, 2026-12-04: added a synthetic case to
  `tests/test_first_boot_restore_stage.py` where `RESTIC_REPOSITORY` is present
  but `RESTIC_PASSWORD_FILE` is absent; `stage()` rejects it before any restore
  subprocess. `PYTHONDONTWRITEBYTECODE=1 python3 -m unittest
  tests.test_first_boot_restore_stage -v` ran all 3 tests successfully. This
  isolates the missing-credential clause of the D05 test checklist; VM evidence
  for the other clauses is recorded above. No live restore, enrollment, or
  production acceptance was performed.
- Release preparation now validates a supplied report with the existing
  orchestration report checker before creating artifacts. It requires both
  profiles and every required passing check, and embeds the report it checked.
  A temporary Git fixture rejected an empty check list before creating the
  output directory. Shell tests, shellcheck and orchestration fixtures passed.
  The requested host must also be present in the report. An expanded fixture
  now checks a valid report reaches the build command and a mismatched host is
  rejected; the expanded shell test passed. A complete release-builder/ISO
  lifecycle remains untested. Release gate session `7410` passed all 29
  required checks and recorded `dirty-or-unavailable` with hardware acceptance
  NOT-RUN in `/tmp/insta-nix-release-report-check.json`. It started before the
  final host check, so it does not establish validation of that last change.
  The later focused shell test and shellcheck passed; rerun the full gate for
  the final tree when resuming.
- Backup staging now rejects direct symlinks even when the configured path
  ends in `/`, including snapshot cleanup. Scheduled restore drills also
  reject `/` and Nix store paths before changing permissions. Both backup
  fixture checks and shellcheck passed; snapshot and shellcheck were rerun
  after the cleanup change. Parent-directory symlinks and concurrent path
  replacement remain outside this evidence.
- Release gate after the backup staging changes passed all 29 required checks.
  Report: `/tmp/insta-nix-release-staging.json`, revision
  `dirty-or-unavailable`; hardware acceptance NOT-RUN. Nix reused cached VM
  outputs where inputs were unchanged.
- The existing deployment rollback VM now includes a fixture that starts
  activation through pinned loopback SSH, disconnects the client and waits for
  watchdog rollback without confirmation. The updated VM test passed; the
  journal reached health-check and rolled-back and the fixture data remained
  unchanged. It still mocks Vault, GC root and boot-entry checks and uses
  a loopback SSH client, so it cannot establish separate-controller or UEFI
  behavior.
- Release gate after the CLI plan change passed all 29 required checks.
  Report: `/tmp/insta-nix-release-cli-plan.json`; revision is
  `dirty-or-unavailable` and hardware acceptance is NOT-RUN.
- F01 backup and restore plans now reuse the data command's argument parser
  and exit before opening the repository or writing status. The shell fixture
  covers an unknown backup flag, rejection of `latest`, and a valid snapshot
  ID. The combined Nix build of shell tests, shellcheck and backup runtime
  exited 0. The earlier release gate predates this CLI change.
- The recovery ISO recheck passed, including rejection of non-interactive
  `insta-nix-bootstrap`, online SSH checks, offline UEFI boot, and preservation
  of the disposable sentinel. Fixture ISO SHA-256:
  `c8ac7e5924c35d3ce1f7e5ac2190a024eec30e2642021ca849ee0467bedf05a6`.
- For the combined D04/F02 test, the actual builder is
  `install/prepare-release.sh`, which requires a clean exact Git revision, an
  enrolled fixture controller public key and output on a block device separate
  from the inventory OS disk. The bundle exported by
  `tests/release-publishing-test.sh` has a synthetic closure and cannot satisfy
  this gate. Use those builder prerequisites inside a disposable VM or a
  disposable fixture checkout with isolated virtual block devices.
- The shell-test gate passed after expanding F01 fixtures for check, release,
  install plan and mocked prepare, deploy plan, and read-only sync. Together
  with the previous fixtures and packaged smoke below, this verifies the
  dispatcher paths exercised. Real privileged deploy and rollback remain
  under E02. Use the handoff in `TODO.md` to resume the remaining work.

- Packaged F01 CLI smoke passed on `laptop-base` and `laptop`: build,
  update, rollback, backup and restore default plans, plus exit 2 for an
  unknown command and a missing build profile. The thin dispatcher item is
  checked off in TODO.
- F01 dispatcher acceptance rechecked, 2026-12-04: all thirteen required
  commands are present, reads and plans are the default, and writes require
  `--apply`. `nix shell --inputs-from . nixpkgs#bats -c env
  REPO_ROOT=/etc/nixos bats tests/shell/insta-nix.bats` passed all 3 tests on
  the current tree, covering help, unknown command, missing argument, status
  `--json` pass-through, dispatch and exit propagation for every command,
  read-only backup/restore/update/rollback plans, rejection of invalid apply
  arguments before controller lookup, and update evidence-path validation.
  This closes the F01 dispatcher item; hosted CI and production deployment
  remain under their own open items.

- Local release gate passed all 29 required checks after the Vault and backup
  changes, including both locked laptop builds, five VM checks and runtime
  smoke. Report: `/tmp/insta-nix-release-vault-backup.ztnzhD.json`.
  The report records `dirty-or-unavailable` and hardware acceptance NOT-RUN.
  Packaged `insta-nix` passed `--help` and the default `install` plan on both
  profiles. The five additional VM packages also built successfully: first
  boot, watchdog quiescing, known-good GC protection, Vault directory
  preservation and deployment rollback. The rollback fixture confirmed
  recovery to the known-good closure and unchanged synthetic user data after
  watchdog expiry. It uses mocked boot entry, Vault and GC checks. Remote
  disconnect and physical boot rollback acceptance remain open.
- `TMPDIR=/var/tmp bash tests/recovery-iso-test.sh` passed after the fixture
  was updated to honor `TMPDIR` and print extraction errors. The recovery
  profile with a synthetic controller key booted in UEFI online and offline,
  passed the extracted-image marker scan and SSH authentication checks, and
  preserved the disposable sentinel disk. Fixture ISO SHA-256:
  `5296671c0868afa20e3fe0b15dcd3bcbb15f7e8cb9bef85a536800ecf84a6c53`.
  The earlier run exited before the content scan and did not retain its error
  log. Combined recovery ISO and release builder acceptance remains open.

- `./scripts/validate.sh` passed after the Vault and backup-script changes on
  the dirty tree. VM package outputs were evaluated by this command and the
  release gate above exercised its required VM checks separately.
- Backup review found that the scheduled restore drill treated `full: false`
  as true and changed staging permissions before rejecting a symlink. The
  app-snapshot staging symlink check also followed the link first. The scripts
  now require an explicit full-read-data check and reject a direct staging
  symlink before changing permissions. Both application-snapshot and
  retention/restore-drill Nix fixture checks passed on the dirty tree;
  parent-directory symlinks and concurrent path replacement are not established
  as protected by these checks. No production restore was run.

- Local `validate-release.sh --results /tmp/insta-nix-release-recheck.json`
  passed all required checks after the remote-install fixture repair; hardware
  owner acceptance was NOT-RUN. Its recorded revision is `dirty-or-unavailable`,
  so it is not evidence for a promoted immutable revision. This run preceded the
  following Vault service change and is stale for the current tree.
- Base-setting review found that the Vault directory service used `install -d`
  on existing paths, which could change their ownership or permissions. It now
  leaves existing directories unchanged, creates missing entries with the owner
  when the Vault root is user-owned, and rejects symlinks. A disposable VM
  passed checks for preserved mode/owner and sentinel, newly created directories,
  and symlink rejection. The fixture exercises directory handling in `/tmp`,
  not physical mount identity; no live Vault was changed. CI configuration now
  includes this VM and the GC-root VM; hosted runs remain unverified.

- Local dirty-tree `validate-release.sh` completed with FAIL only for `vm-e2e`;
  both laptop builds, static checks, other required VMs and runtime smoke passed.
  The report is `/tmp/insta-nix-release-current-validation.json` and identifies
  the revision as dirty, so it is not release evidence. The failed fixture
  omitted authenticated `inventory.json` from the installed verification bundle;
  after fixing that, it also needed `jq` in the installed fixture. The targeted
  `.#remote-install-e2e` VM then passed. The later release gate result is recorded
  above; owner hardware acceptance was not run.

- E02 preparation rechecks time after durable evidence and journal writes,
  before arming; an expired deadline or backward clock leaves the journal in
  `prepared`. The deployment fixture check passed with a simulated expiry
  during evidence writes. This is not a crash/reboot or production test.

- E02 evidence creation now writes and fsyncs a private temporary file before
  publishing its final name without replacement. A synthetic interrupted-write
  fixture confirms no partial final file is left and retry succeeds; the E02
  deployment fixture check passed. An actual power loss between publishing and
  temporary-link cleanup can leave extra links and fail closed for inspection;
  crash/reboot and real deployment remain unverified.

- E02 preparation can now resume a matching `prepared` journal and reuse only
  identical, private evidence files after rerunning preflight and watchdog
  readiness. It retains the original operation ID and deadline; changed files,
  other journal phases and expired deadlines fail closed. The synthetic
  deployment fixture check passed. Partially written or unsafe evidence still
  requires operator inspection; crash/reboot recovery was not tested in a VM.

- An earlier `./scripts/validate.sh` passed on the dirty development tree after
  formatting Nix files and grouping repeated attributes reported by statix.
  It evaluated all four NixOS profiles and ran the flake checks, including
  first-boot, deployment and orchestration fixtures, shell tests, formatting,
  statix, deadnix and shellcheck. VM package outputs were evaluated, not run by
  this command. This does not establish a clean immutable revision or full
  release/physical acceptance. A pre-existing ZFS default warning was emitted.

- Current dirty-tree batch validation passed: `nix build --no-link
  --no-update-lock-file --no-write-lock-file .#checks.x86_64-linux.shellcheck
  .#checks.x86_64-linux.shell-tests
  .#checks.x86_64-linux.deployment-contract-fixtures`. Earlier attempts found
  sandbox-only fixture failures: copied `flake.lock` was read-only and mock
  scripts relied on `/usr/bin/env`. Fixture copies are now writable and mock
  shebangs use the sandbox Bash. The complete release gate, hosted CI and
  exact immutable revision remain unvalidated.

- E03/E02 GC-root verification corrected: `nix-store --query --roots` returns
  `root -> store-path`, not a bare root. The deployment fixture check and
  `.#known-good-gc-vm` passed on the dirty tree. The disposable VM creates a
  store path unrelated to its system closure, confirms its direct root and
  survival through GC, then removes the fixture root and confirms collection.
  Root enrollment/rotation for a real known-good generation remains unimplemented.
  During diagnosis, a host `nix-store --query --roots` command automatically
  removed stale GC and temporary-root links; it did not run host GC.

- Added the known-good retention plan separating Nix GC-root protection from
  retention of signed release bundles. The current E02 plan verifies an existing
  approved root, closure and boot entry; root creation and rotation and artifact
  backend enrollment remain incomplete. A later VM fixture is recorded above.
  No live GC root or artifact was changed.

- E02 apply now prints the freshly verified preflight report and closure diff
  before creating the journal or starting activation. The deployment fixture
  check passed on the dirty tree and asserts that the report is visible before
  the activation callback. This is mocked validation, not release approval or
  a production deployment.

- E02 VM timer-expiry fixture passed (`deployment-rollback-vm`; test script
  335.22 seconds). A synthetic journal was placed in an interrupted activation
  phase with a short deadline; the actual systemd timer invoked the watchdog,
  recorded verified rollback and preserved the user-data sentinel. The command
  session handle expired after completion; the Nix build log and valid output
  path independently confirm success. The journal deadline was injected and
  there was no live SSH disconnect or in-flight activation in this case;
  disk/Vault, GC root and boot-entry checks remain mocked. This does not prove
  production recovery or full E02 acceptance.

- E02 synthetic rollback VM passed with the packaged `--confirm` command over
  loopback SSH, using strict checking against a pinned fixture host key. It
  observes a healthy candidate pending confirmation, commits after reconnect,
  then performs manual rollback. Identity, Vault, GC root and boot-entry checks
  are mocked and the bootloader hook is a no-op. This does not prove a remote
  controller path, SSH disconnect recovery, production identity or UEFI boot.
  An earlier run was interrupted after a prolonged hang; the fixture now uses
  `ssh -n` and a 30-second timeout. The module remains disabled by default.

- E02 experimental `--confirm` accepts the exact approved contract and operation
  before deadline, then rechecks candidate health and watchdog before committing.
  Fixtures passed for wrong operation, expiry, failed health and a competing
  rollback. The CLI requires SSH_CONNECTION, which is a forgeable environment
  indicator, not authenticated proof; the operator must independently verify
  SSH host identity and access. The SSH/CLI path and updated package have not
  been tested end to end in a VM, so E02 remains disabled and not production-ready.

- E02 safety correction: local service health and a default route do not prove
  remote SSH reconnection. The activation worker now leaves a healthy candidate
  in `health-check` with its watchdog armed instead of marking it committed.
  The confirmation command was added later; see the newer entry above. Without
  confirmation such deployments time out and roll back. The deployment fixture check passed with a
  missing-confirmation case. Later VM evidence for this phase is recorded above.
  Do not enable E02 for production.

- E02 synthetic VM now also activates a healthy specialisation, requests manual
  rollback through the packaged CLI using the recorded contract digest, and
  confirms the known-good system and user-data sentinel. The full
  `.#deployment-rollback-vm` check passed on the dirty tree. Disk/Vault, GC root
  and boot-entry checks remain mocked, and its bootloader hook is a no-op; this
  is not production, UEFI or SSH-loss acceptance. Earlier attempts exposed
  fixture quoting, argument forwarding, unloaded-unit reset and missing jq;
  these were corrected before the successful run.

- E02 manual rollback fixture now also rejects a separately valid but different
  contract/known-good target without starting the watchdog or changing the
  committed journal. The deployment-contract-fixtures Nix check passed on the
  dirty tree. This is mocked evidence, not VM or production validation.

- E02 experimental manual rollback now records a request against the exact
  approved contract and starts the watchdog asynchronously; a failed start
  leaves the request durable for retry. Mocked deployment fixtures passed,
  including incorrect approval and retry. Later synthetic VM evidence is
  recorded above; the module remains disabled and not production-ready. No live activation or rollback was performed.

- E02 synthetic generation rollback VM passed via `nix build --no-link
  --no-update-lock-file --no-write-lock-file .#deployment-rollback-vm` on the
  dirty tree. It switches to a real NixOS specialisation with a failed critical
  service, observes health failure, uses the watchdog to switch back and
  verifies journal, user-data sentinel and reboot persistence. Disk/Vault, GC
  root and boot-entry checks are mocked; an external bootloader hook is a no-op.
  The first VM runs failed because the default fixture GRUB attempted installation
  on an unsuitable virtual disk; the fixture now uses the explicit no-op hook.
  This does not prove real bootloader/UEFI, signed release, SSH loss, automatic
  timer expiry or production rollback. CI configuration includes the test but
  hosted execution remains unverified.

- E02 experimental controller now binds exact digest approval, reruns the full
  read-only plan, requires watchdog readiness, records an armed journal and
  starts the dedicated unit asynchronously. Apply requires root, the fixed
  private state/GC-root paths, and the immutable Nix-store controller; the
  module remains disabled by default. Mocked controller/prepare fixtures passed,
  including failed preflight and approval. The bundled CLI build passed before
  the latest deadline recheck change; the E02 fixture check passed afterward.
  Manual rollback was unavailable at that point; see the newer entry above.
  End-to-end activation, rollback,
  reboot/SSH loss and hosted or production use remain unverified; do not enable
  the module in production before those gates pass.

- E02 synthetic VM: `nix build --no-link --no-update-lock-file
  --no-write-lock-file .#deployment-watchdog-vm` passed with real systemd
  before and after a disposable VM reboot. The fixture starts a synthetic
  activation unit with a child process, invokes the actual quiesce helper,
  and confirms the unit and child stop. The first run failed after reboot
  because the test driver did not enable QEMU reboot; setting
  `allow_reboot=True` fixed the fixture. CI job added but not run on hosted CI.
  This covers quiescing only, not a real activation, timer expiry, SSH loss,
  Nix generation rollback, physical hardware or data integrity.

- The experimental worker rechecks host identity, protected known-good and
  candidate closures, boot entry and watchdog readiness. The watchdog stops
  the activation unit before rollback, checks the known-good closure and
  verifies critical health afterward. Contract-bound health checks, locked
  journal transitions, expiry and failure recovery have synthetic fixtures.
  Alert delivery, real rollback and the complete activation race remain unproven.
  Contracts now require `healthPolicy`; earlier draft approvals must be renewed.
- A missing packaged Python dependency was found by an isolated import, fixed,
  and covered by a build-time import check. The current development checkout is
  dirty; these results do not attest an immutable release revision.

- F01 update dispatch now invokes the existing single-input candidate workflow
  only with explicit `--apply`, a supported input and distinct absolute evidence
  paths. The workflow rejects dangling symlink evidence paths. Mocked CLI and
  candidate Bats fixtures passed (3 tests), including exit propagation and the
  symlink case. This does not prove hosted CI or a real update/PR.
- Documented `minimal` label mounts as manual-only pending an approved
  provisioning contract. No Disko entrypoint was retired.

- E03 app drift partial: both reconcilers accept `--plan --read-only`, which
  does not create their state or lock files, and doctor runs bounded plans in
  the caller's scope. Other scopes or failed plans report unknown. The CLI sync
  plan also uses this mode. Both Nix reconciler fixture checks passed, including
  no-state and invalid read-only/apply cases; 18 doctor fixtures and the CLI
  fixture passed. Real multi-user service execution and E03 acceptance remain
  unverified.

- F01 partial: added an `insta-nix` dispatcher and common laptop-profile Nix
  package. Read and plan are the default; available writes require `--apply`.
  A mocked dispatch fixture passed, covering help, unknown command, missing
  argument, exit propagation and backup default/apply. The CLI derivation built
  from the laptop configuration. An attempted build of the whole
  `environment.systemPackages` attribute failed because it is a list, not a
  derivation; the specific CLI derivation was then built successfully. Packaged
  help and install plan are verified on both profiles. Experimental apply and
  rollback are described above. Remaining dispatch acceptance keeps F01 open.

- E03 monitoring partial: added an opt-in hourly systemd timer with a two-minute
  limit; it logs the redacted doctor report locally and fails on detected failed
  checks. Doctor excludes the monitor's own previous failed unit to avoid a
  self-sustaining alarm. The 17 doctor Bats fixtures passed and Nix evaluation
  with the timer enabled returned `hourly`. No service was activated on the
  host; the later `.#monitor-vm` record covers package build and timer execution
  in a disposable VM. Notification delivery and production monitoring remain
  unverified. Optional unknown checks do not make the monitor fail.

- E03 theme retention partial: theme publication now validates generation and
  previous/current symlinks under the existing lock, records the prior target,
  and refuses unsafe links. It does not delete older generations. The Bats
  fixture `tests/shell/theme-retention.bats` passed once with a previous
  generation and an invalid current symlink. Nix evaluation of the laptop
  rendered theme-apply text also passed. This does not prove desktop reload,
  concurrent/interrupted publication, rollback UI or production behavior.

- E03 partial: doctor compares active, booted and requested closures and the
  checkout revision/dirty state with an explicitly owner-managed desired-release
  record. It reports pending reboot separately, and reports missing or malformed
  records as unknown. It does not authenticate that record or repair drift.
  `nix shell --inputs-from . nixpkgs#bats nixpkgs#jq -c env REPO_ROOT=/etc/nixos
  bats tests/shell/doctor.bats` passed all 16 fixture tests on the dirty tree,
  including match, pending reboot, changed checkout, different active closure
  and malformed revision. Further E03 implementation and acceptance remain
  incomplete; later entries above record subsequent progress.

- Added an operations and recovery runbook covering the current limitations and
  links to the detailed install and restore procedures. This is documentation,
  not F02 lifecycle or physical acceptance.

- E02 read-only contract, journal, watchdog decision, closure and boot-entry
  fixtures: `nix build --no-link --no-update-lock-file --no-write-lock-file
  .#checks.x86_64-linux.deployment-contract-fixtures` passed on the current
  dirty tree after the closure, boot-entry and watchdog changes. Host, Vault,
  Nix root and release evidence are mocked; this is not a deployment test.
- The plan verifies signed release and pinned inventory evidence, checks backup
  age, active and booted known-good paths, GC root, space, both closures and a
  systemd-boot entry, and reports a closure diff. These checks do not prove
  firmware can boot the entry or authorize activation.

- E01 work started: a weekly/manual workflow prepares one input at a time,
  validates lock graph and follows, runs A01, and uploads changed candidates
  using read-only repository permissions. An opt-in PR step requires an
  owner-configured `DEPENDENCY_PR_TOKEN` and `DEPENDENCY_PR_ENABLED=true`; the
  token must have repository contents and pull-request write permissions and
  be capable of triggering PR workflows. Manual dispatch defaults to dry-run;
  scheduled runs can create PRs only when the owner enables the variable.
  No token is configured by this change
  and no PR was created. The PR step rejects a candidate if main changed during
  validation. The workflow does not run the full release gate before
  opening a PR; the existing PR validation workflow runs it after creation.
  A synthetic validator fixture was added. Validator also rejects changed source identity
  or metadata-only revisions and extra top-level lock fields. Additional cases
  cover no change, unsupported inputs, follows and unrelated graph changes.
- PR creation was extracted into a script; a local Git/GitHub mock fixture
  covers duplicate PR, denied API permission, stale main, dry-run and unrelated
  untracked files. No remote action was performed.
- Immediately before creating a PR, the script now revalidates the current
  lockfile against the exact base commit and checks the reported revisions;
  the mock fixture includes a mismatched candidate revision.
- E01 synthetic validation on the current dirty tree: `nix build --no-link
  --no-update-lock-file --no-write-lock-file
  .#checks.x86_64-linux.update-candidate-fixtures` passed 3 Python tests;
  `nix shell --inputs-from . nixpkgs#bats -c env REPO_ROOT=/etc/nixos bats
  tests/shell/update-pr.bats` passed its mock GitHub/Git fixture. Hosted runs,
  actual update/build failures and token-triggered PR validation remain unproven.
- Candidate preparation and A01 invocation now run through a script; a new
  synthetic fixture covers no-change, failed update, failed validation and a
  lockfile modified during validation. `nix shell --inputs-from . nixpkgs#bats
  -c env REPO_ROOT=/etc/nixos bats tests/shell/update-candidate.bats
  tests/shell/update-pr.bats` passed both fixture groups on the current dirty
  tree; no network or real PR was used.
- A01 checks diffs and runs `nix flake check`; it does not require the candidate
  checkout to be clean. The two Bats fixture groups above were rerun and passed
  after adding the successful changed-candidate case. Validation is mocked in
  that fixture; hosted token-triggered PR checks remain unverified.
- [DEPENDENCY-UPDATES.md](./DEPENDENCY-UPDATES.md) records owner configuration,
  token-triggered PR validation requirements, dry-run and stale-branch handling.

Validation on the current dirty tree: `nix build --no-link --keep-going
--no-update-lock-file --no-write-lock-file
.#checks.x86_64-linux.first-boot-fixtures
.#checks.x86_64-linux.first-boot .#first-boot-vm` exited 0 after the fixture
repairs documented below. Python ran 72 tests successfully; the Nix module
check passed (cached on rerun); the disposable VM ran successfully including
reboot (84.60 seconds). VM release and app/tool inputs were synthetic, and
secret/Vault prerequisite checks were mocked. This does not establish full
D05 acceptance, actual release-builder coverage, production enrollment or
physical-machine acceptance. No real disks or credentials were used.

- Added an experimental console bootstrap menu to the custom recovery ISO.
  It requires a verified release and only lists the whole-disk by-id and serial
  matching its authenticated inventory. It delegates each operation to the
  existing installer; disk preparation still requires its serial confirmation
  and safety checks. Serial whitespace normalization matches preflight.
  `nix shell --inputs-from . nixpkgs#bats -c env
  REPO_ROOT=/etc/nixos bats tests/shell/install-menu.bats` passed its one
  terminal/no-selection and tampered-inventory fixture; ISO integration and disk-selection/install
  flows have not been validated. No real disk was modified.
- The installer now verifies the inventory checksum before preflight or any
  other use, and rejects a missing or duplicated inventory entry. This fixes a
  gap where preflight could read a changed sidecar despite a pinned manifest;
  the synthetic tampering fixture passed.
- Installer and release verifier now require unique, recognized manifest
  entries for `closure.nar`, `source.bundle` and `release` (plus inventory in
  signed mode). This prevents an unlisted artifact from bypassing checksum
  verification. On the current dirty tree, `nix shell --inputs-from .
  nixpkgs#bats -c env REPO_ROOT=/etc/nixos bats tests/shell/install-menu.bats`
  and `nix shell --inputs-from . nixpkgs#jq nixpkgs#openssh -c bash
  tests/release-publishing-test.sh` both passed. Publication in the latter used
  only a temporary synthetic backend and generated fixture keys.
- Installer and verifier now retain the independently pinned manifest contents
  for subsequent checksum and signature checks instead of reopening the path.
  The verifier also retains the pinned trust anchor, signed metadata, release
  and inventory for its comparisons. The menu fixture and synthetic
  release-publishing fixture passed with manifest and signed-metadata swaps.
  These checks do not establish artifact immutability throughout later
  installation or publication.
- Publication now re-verifies the copied signed release and repeats the
  secret-like content scan before its final marker. The synthetic publishing
  fixture passed, including a metadata swap during copy; only a temporary local
  fixture store and generated keys were used. No production publish occurred.

- Restore review now includes the destination parent's device and inode in the
  approval digest. Copy checks that identity after opening and immediately
  before publication; fixtures cover replacement after review and movement
  during copying. These changes and the other D05 prototype changes have not
  yet been tested. FIRST-BOOT.md now describes the implemented experimental
  apply path and its trust boundary consistently.
- The path can still be renamed between the final check and the atomic rename;
  destination parent and its ancestors must not be concurrently writable by
  untrusted actors. Audit and resolve this race before production use.
- Directory payloads now publish from an opened private container descriptor,
  preventing replacement of its name from substituting the source payload.
  Empty containers are retained where another principal can replace their name;
  partial containers are retained as before. Fixture untested.
- Restore copy now compares the temporary output with reviewed source content,
  ownership and modes immediately before publication. A tampered-copy fixture
  was added; it has not been run and does not eliminate concurrent path races.
  A fixture also checks that mismatched UID or GID is not accepted as complete.
- Review now lists nested symlink paths and targets in its bound digest so the
  owner can inspect them before approval. This change has not been tested.
- Restore approval now requires the owner to declare whether selected paths
  exclude credentials or have explicitly enrolled credentials. The latter
  requires an additional digest confirmation at approval and apply. This is an
  owner attestation, not automatic credential detection. The fixture also
  checks that an unspecified policy cannot be approved; it is untested.
- Restore review discovers plaintext SQLite headers in mapped sources and
  requires each detected database to be selected for integrity checking.
  Encrypted and non-SQLite databases still require owner identification; this
  change and its fixture have not been tested.
- D05 remains in progress; complete the implementation and run the planned
  grouped fixture and VM validation before recording acceptance.
- First grouped D05 validation on the dirty tree: the Nix module check built;
  Python fixtures failed 2 of 72 cases (a sandbox-disallowed setuid chmod and
  a retry fixture that did not re-establish an invalidated prerequisite). The
  VM reached its reboot but the driver disconnected because reboot was not
  enabled at startup. Fixtures were corrected; a rerun is required.
- Added an experimental acceptance CLI and journal helper that recheck live
  deployment, all reconciliation scopes and restore, with owner actions bound
  to an explicitly confirmed contract. Fixtures and end-to-end behavior are
  untested; no acceptance has been claimed.
- Added a disposable VM fixture for journal persistence across reboot and an
  actual privilege-dropped user reconciliation plan, including a synthetic
  network failure and retry without an early acceptance marker, and a synthetic
  restore with wrong-ownership/conflict checks, SQLite integrity and an
  interrupted-copy retry.
  The fixture also starts the packaged base service with a mismatched closure
  and checks that multi-user boot remains active.
  Missing-secret and Vault rejection,
  plus invalid snapshot-ID and a mocked missing-snapshot failure, are represented
  by synthetic VM checks. The VM fixture also initializes a disposable Restic
  repository on its own virtual disk and calls the real C04 wrapper with a
  missing snapshot ID, expecting a retained empty staging directory; it also
  stages a real synthetic snapshot via the same wrapper, exercises the actual
  review/approval/apply journal path, and checks a restored SQLite database
  across reboot without rewriting the already-restored file. Secret/Vault
  prerequisites are stubbed in that workflow. It also generates a signed
  synthetic bundle and checks it with the packaged verifier, including
  metadata tampering. The fixture now exercises synthetic acceptance and
  invalidation/retry on offline user reconciliation; it does not use the actual
  release builder or real secret/Vault enrollment.
  It does not cover the complete D05
  lifecycle or signed release; it has not been run.
- The VM fixture is a flake package and has a separate validation CI job, but
  is not currently a required release-gate report check. Adding it to the
  schema-1 verifier would also reject older signed validation reports; preserve
  or explicitly version that contract when integrating it into release evidence.
  The new CI job has not run.
- Base, secrets, Vault, staging and restore can now accept a separately pinned
  signed-release transition after reboot, while still running base health
  checks. Base timer options default off and require both configuration path
  and SHA-256. Transition, its service integration and fixtures are untested;
  do not treat it as production-ready or proof of an authorized activation.
- Base verification also requires active and booted paths to match, preventing
  a pending switch from being treated as a verified base. Fixture untested.
- Base, secrets and Vault checks are launched by their independent timers,
  with a 35-minute service timeout for signed release verification; they no
  longer attach directly to multi-user.target. Nix fixture coverage is unrun.
- Added an experimental command to journal an already booted signed release,
  checking the approved manifest, metadata, active and booted paths, base
  health, secret metadata, Vault and the pinned inventory against the signed
  release and its authenticated checksum list. It never activates a generation.
  The timer requires the optional transition configuration to recognize the new
  generation. Synthetic
  fixtures cover wrong inventory and approved system as well as a missing
  verification; they have not been run.
- Restore apply now requires explicit base, secret and Vault inputs and
  rechecks their journal digests and live state before each mapping. Fixtures
  cover mismatched records and failed live checks; changes remain untested.
  Review remains a preview and does not itself prove live prerequisites.
- A failed live prerequisite now fails restore apply without invalidating an
  unchanged review approval; this keeps retry possible after recovery. The
  regression fixtures include failure between two mappings and have not been run.
- C04 verifies the pinned Restic repository ID through `restic cat config`
  before restore. Staging now accepts its normal explicit test-fixture value
  `0` while still rejecting enabled test overrides; the fixture is untested.
- A requested prerequisite digest mismatch now invalidates only the
  dependent completion, preserving the independently recorded prerequisite;
  failed live verification still invalidates the prerequisite and downstream
  records. A regression fixture was added, pending the grouped D05 test run.
- Restore review also rejects setuid, setgid and sticky bits, which the
  experimental copy path cannot preserve; a fixture was added but not run.
- FIRST-BOOT.md records the manual restore order. Status now reports login,
  OAuth, MFA and application verification as requiring owner review, with
  applicability unknown; this status change has not been tested. Service
  orchestration and tracking completion of those actions remain unimplemented.
- B02/B03 integration must use the existing system-scope service for system
  Flatpaks and the owning user's service for user Flatpaks and developer
  tools; both user reconcilers explicitly reject root. Their `--plan` modes
  write status files, and `--status` is persisted evidence rather than a fresh
  check. Do not treat either as an independently verified completion marker.
- Added an experimental fresh-plan checker that enforces the executing UID,
  immutable reconciler/manifest paths and scope-specific clean summaries. A
  separate helper checks that both paths and their resolved symlink targets
  belong to an approved system closure.
  An experimental apply helper requires an input-bound approval and checks
  deployment, closure and a fresh postcondition. A journal helper binds this
  to a deployment prerequisite but requires a caller-supplied live verifier;
  it does not bridge root and user journals. Reconciler subprocesses receive a
  restricted environment that omits shell and loader overrides. An experimental
  CLI binds the same signed-release verifier and defaults to a read-only plan
  exposing its approved inputs. An experimental root controller now starts
  user-scope work in a process dropped to the approved user's UID/GID while it
  retains the root journal. Synthetic fixtures, privilege dropping, session
  integration and the full service workflow remain untested.

## Quick summary

- Tasks through D04 are complete at the implementation level.
- Results are synthetic or VM-based unless a handoff record says otherwise.
- Production secrets, backup, publishing, and physical installation are **not**
  enabled.
- D05 is in progress; prototype fixtures have passed, while production
  enrollment and full lifecycle acceptance remain outstanding.
- Owner decisions still pending: O01, O02, O03, O06, O07, O08, O09, and O10.
- The task ledger shows current state. The handoff records hold the detailed
  evidence.

This file is an evidence log. It is intentionally detailed. For a short list of
remaining work, read [`TODO.md`](./TODO.md).

## Baseline

| Field | Value |
|---|---|
| Recorded | 2026-12-02 |
| Repository | <https://github.com/WillGle/insta-nix> |
| Checkout | `/etc/nixos` (owner-directed session checkout) |
| Branch | `main` |
| HEAD | `e6043e4d3cf317c0220ab3578ee8b7ebdb705bf5` |
| HEAD subject | `Harden desktop runtime and expose hardware settings` |
| Original goal baseline commit | `e6043e4d3cf317c0220ab3578ee8b7ebdb705bf5` (matches HEAD) |
| Known-good tag | `stable-2026.12.02` -> `e6043e4d3cf317c0220ab3578ee8b7ebdb705bf5` (matches baseline) |
| Other tag observed | `v0.3.0` |
| Working tree at A00 start | `?? goal.md` only; no tracked modifications |
| Host inventory | NOT CAPTURED - no owner permission was granted; A00 made no host inventory reads |
| Live system changes | None |

### Historical evidence supplied by the owner

These facts come from the original goal specification and are recorded as
provenance, not as a new verification run by A00.

- GitHub Actions run
  <https://github.com/WillGle/insta-nix/actions/runs/46841871597> reported four
  successful jobs.
- The owner ran `scripts/validate-release.sh`; its visible output reached
  successful Restic restore verification.

### Baseline sources inspected

- The original local goal specification (retired; remaining work is in
  `docs/automation/TODO.md`), `README.md`, `modules/README.md`, `docs/README.md`
- `flake.nix`, `.github/workflows/validation.yml`
- `docs/guides/INSTALL.md`
- `Makefile`, `scripts/validate.sh`, `scripts/validate-release.sh`
- `install.sh` and the `install/` scripts
- `tests/remote-install-storage.nix`, `tests/remote-install-e2e.nix`,
  `tests/shell/*.bats`

### Preserved baseline interfaces

- Flake configurations: `laptop`, `laptop-base`, `minimal`.
- Flake packages: `remote-install-storage-test`, `remote-install-e2e`.
- Installer modes: `--check-bundle`, `--preflight`, `--prepare-disk`,
  `--install-mounted`, `--repair-boot`, `--verify`.
- Release preparation: `install/prepare-release.sh COMMIT HOST OUTPUT_DIRECTORY`
  producing `closure.nar`, `source.bundle`, a six-line `release`, and
  `SHA256SUMS`.
- Data lifecycle: `install/data.sh backup|check|restore`.
- Validation entrypoints: `scripts/validate.sh`, `scripts/validate-release.sh`,
  `tests/shell/`, and both remote-install VM tests.
- Existing storage UUIDs and hardware facts remain host data and were not read
  or changed by A00.

## Owner decisions

No values in this table were supplied for A00. Implementation may proceed only
where a task does not require the missing value; production activation stays
blocked until the owner confirms it.

| ID | Required input | Status | Tasks affected |
|---|---|---|---|
| O01 | Controller SSH public key and trusted host fingerprint policy; `hosts/laptop/ssh-keys.nix` is currently empty | PENDING - owner input | D03, D04, E02 |
| O02 | Machine inventory: exact OS disk by-id + serial, Vault physical identity and filesystem UUID, root/ESP UUIDs | PENDING - owner input | D01, D03, D04, E02 |
| O03 | Backup backend: external disk, NAS, or remote Restic repository plus independent recovery credentials | PARTIAL - owner selected a home NAS, but it is not online. C02 uses a disabled placeholder repository and refuses production activation until the owner supplies the real repository address and independent recovery credentials | C02, C04, D05 |
| O04 | Backup retention: proposed daily backup, policy tier (daily/weekly/monthly), integrity-check interval, restore-drill interval | RESOLVED - **Mức B** (Tier B) approved by the owner: 7 daily / 4 weekly / 1 monthly; weekly integrity check; quarterly restore drill | C02, C04 |
| O05 | Secrets backend: sops-nix + age or agenix, with pinned-option verification | RESOLVED - **sops-nix + age** approved by the owner; implementation recorded in C01 | C01, C02, D02 |
| O06 | Persistent builder/cache/artifact storage, limits, credentials, retention, and signing trust anchor | PENDING - owner input | D02, E01 |
| O07 | Flatpak version policy: reconcile desired apps on stable branch, no unsolicited updates/removals, explicit update command | PENDING - owner approval | B01, B02 |
| O08 | Approved external tools and model inventory, including source, version, scope, and optional model/quantization | PENDING - owner input | B03, B04 |
| O09 | Recovery ISO/network policy: Ethernet/approved network, controller key, verified host identity | PENDING - owner input | D03, D04 |
| O10 | Deployment policy: approval gates for activation, destructive restore, disk formatting, and reboot | PENDING - owner approval | D04, D05, E02, F01 |

## Task ledger

D05 follow-up (NOT RUN): the restore review CLI can optionally recheck the
private staging receipt, completed journal entry and staging fingerprint for
the selected snapshot. It reports local evidence, not fresh repository
verification or approval to write live data.
An explicit `--approve-review` option now records a conflict-free review by its
exact digest after rechecking the receipt and plan. It never applies restored
files. This code and its fixture are NOT RUN.
An unexposed restore-copy prototype now copies a single reviewed mapping into a
temporary sibling, verifies bytes, applies explicit ownership, rechecks source
fingerprints and publishes using Linux atomic no-replace rename. It leaves
partial temporary entries for manual review on failure. It is not connected to
the approval/journal workflow and must not be used for production. Its fixture
cases are NOT RUN.
The untested copy prototype also compares restored files with staged content,
expected modes and explicit uid/gid before any caller may record completion.
An untested explicit restore-apply command now connects that prototype to the
approved review digest and journal. It refuses conflicting destinations,
rechecks staging, and can resume targets that exactly match. Symlinks, special
files, extended attributes and hard-link fidelity are not supported; production
use and D05 acceptance remain blocked pending implementation and testing.
Nested symlinks are now represented and copied without following them in the
untested prototype. Top-level symlink mappings and unsupported special-file,
extended-attribute and hard-link cases still fail closed.
An unrun fixture now covers interruption between two mappings, then retries
only the missing target without overwriting the first. No live restore was run.
The untested review now rejects source hard links and extended attributes
because the copy prototype cannot preserve them; staging fingerprints include
attribute contents. This prevents a silent claim of complete metadata restore.
The untested fingerprint implementation now also compares directory and file
metadata before and after inspection to detect ordinary concurrent changes.

D05 started, 2026-12-04: added an initial standalone first-boot state
primitive and temporary-directory fixtures in `install/first_boot_state.py`
and `tests/test_first_boot_state.py`. It uses private locked state, atomic
replacement, per-task input digests, and refuses completion without a started
record. It is not wired to any provisioning service, cannot itself verify
external postconditions, and has NOT been tested. The rest of D05, including
approved restore mappings, real callers, systemd integration and VM acceptance,
remains outstanding. No production service or data was changed.
The in-progress `first_boot_step.py` adds an unexposed callback runner that
rechecks postconditions before marking a task complete and invalidates stale
completion. Its synthetic fixtures have not been run; it does not itself bind
approved operations, implement dependency ordering, or authorize any action.
Follow-up, NOT RUN: the prototype now records a dependency graph, requires
caller-supplied fresh checks of direct prerequisite records, and invalidates
downstream state when a prerequisite restarts. These are framework primitives;
they are not yet wired to actual services or a production enrollment policy.
The untested step runner now invalidates completed prerequisite and downstream
records if a fresh prerequisite check fails, rather than leaving stale success
visible in the status report.
The prototype also exposes an untested read-only status snapshot with pending
tasks and an explicit `liveVerification: not-run`; it creates no state files
and does not treat a recorded completion as proof of current system health.
An untested `first_boot_restore.py` prototype creates read-only mapping and
conflict previews from staged synthetic files. It rejects traversal, symlinks,
special files and overlapping destinations; it does not approve or apply a
restore and its output must not be treated as a write authorization.
An untested `first_boot_restore_plan.py` CLI reads a bounded schema-1 mapping
file and reports conflicts without writing; it explicitly reports staging
verification as not checked. It is not packaged or integrated into first boot.
Its illustrative development-only usage is documented in
`docs/automation/FIRST-BOOT.md`; no user or production paths are enrolled.
An untested `first_boot_integrity.py` prototype checks an explicitly selected
offline SQLite export without writing it, rejects WAL/SHM/journal sidecars,
and reports that snapshot provenance remains unchecked. It is not integrated
into the restore workflow and does not validate application-level semantics.
The untested review CLI now accepts an optional explicit SQLite export list,
checks each export belongs to a mapped source and runs the structural check;
it still does not verify staging provenance or perform restore writes.
The untested preview also computes a digest over selected staged content and
metadata; no restore application currently consumes or enforces that digest.
The review CLI can now bind an explicitly supplied full snapshot ID, staging
path, mappings and preview results into a review digest. This is untested and
is neither owner approval nor evidence that staging came from that snapshot.
An untested staging helper can invoke the existing C04 `restore` interface with
a full snapshot ID and a new directory under a private owner-controlled parent.
It keeps partial output on failure and never applies files to live destinations.
The helper is not connected to services, approval, or the state journal.
An untested interruption fixture now asserts a task left `started` by an
interrupt is retried after a fresh check, without recording completion early.
Staged restore is deliberately not exposed as a CLI until it can be bound to
prerequisite revalidation and independently verifiable recovery evidence.
An untested experimental staging CLI is now packaged with the optional module.
It defaults to a non-mutating plan; `--apply` requires repeating the full
snapshot ID and revalidates the base, enrolled secrets and Vault. No live
restore or automatic staging service is provided.
The untested staging helper now fingerprints restored content and can compare
it later, including symlinks without following them. Supplied evidence is not
authenticated or durable on its own; it is not yet wired to the journal.
An untested staging workflow now writes a private atomic receipt binding the
pinned repository, snapshot, target and content fingerprint, and rechecks it
under the first-boot journal lock. It requires caller-provided secrets and Vault
prerequisite checks. It is not yet exposed as a service or owner-facing command.
An untested first-boot base checker now binds an explicit expected booted
closure to the existing laptop-base doctor and requires named critical checks
to pass. It has not been packaged or wired into systemd and does not establish
release signature or disk/Vault identity by itself.
An untested, disabled-by-default `instaNix.firstBoot` NixOS module now packages
the base checker for both laptop profiles. When explicitly enabled with an
approved closure, a separate oneshot service checks base health without making
it a boot prerequisite. No secrets, applications or restore operation is wired.
An untested optional secrets verification unit now calls a selected C01 checker
for an explicit nonempty enrolled metadata manifest after the base check; it
does not create or recover credentials and is disabled by default. Deployment,
applications, Vault, and restore remain unimplemented in this module.
The untested secrets check additionally requires the C01 report to enumerate
every manifest entry exactly once, with matching required flags and acceptable
states; a successful exit alone is insufficient.
Its untested report validation also binds each secret's path, purpose and
application to the enrolled manifest, without reading credential contents.
The first-boot C01 reader now permits NixOS `/etc` manifest symlinks only when
they resolve into `/nix/store`; a non-store symlink fixture was added. This
integration change remains untested.
The untested base, secrets and Vault input digests now include their checker
and shared journal implementation bytes, so a code change invalidates old
completion records. Restore review and application versioning remains separate.
The untested restore review digest now includes review, staging, copy, apply
and journal code versions. Changes to these components require a new review.
The untested staging receipt binding also incorporates staging and journal code
versions, so old staging completion is not accepted after implementation changes.
An untested optional Vault unit now binds a configured inventory digest and
whole-disk identity, revalidates the base, and calls the existing read-only
boot-disk/Vault check. It does not mount, format, or otherwise change a disk.
The untested module now defines separate hourly retry timers for enabled base,
secrets and Vault checks; no timer is enabled by the default configuration.
It also packages an untested read-only status command that reports pending
tasks when no state directory exists and never claims live verification.

C04 schedule follow-up, 2026-12-04: changed the default staged restore drill
to the owner-approved quarterly schedule and updated the runbook. The disabled
production policy remains disabled. `systemd-analyze calendar quarterly`
resolved to January, April, July and October; `nix build --no-link
--no-update-lock-file --no-write-lock-file .#checks.x86_64-linux.backup`
exited 0, including a timer schedule assertion. Build log:
`/tmp/insta-nix-quarterly-20261204.log`. No production timer was activated.

D02 verifier follow-up, 2026-12-04: `scripts/verify-release.sh` now requires
the release gate's complete unique mandatory check set, both profiles, matching
architecture and commit, and equality between signed and external validation
reports. `bash tests/release-publishing-test.sh` exited 0; signed synthetic
fixtures cover absent, duplicate and downgraded checks, missing profile, and
report mismatch. Log: `/tmp/insta-nix-d02-validation-20261204.log`.
`./scripts/validate-release.sh --results /tmp/insta-nix-d02-gate-20261204.json`
exited 0: all required checks passed; both orchestration installation VMs were
rebuilt and executed, while other Nix results may use cache. The report records
`dirty-or-unavailable`, not an immutable release; hardware acceptance is NOT
RUN. No production publishing, disk mutation, reboot or secrets were used.
The required-check lists in the verifier, D04 helper and fixture are currently
separate and must be kept in sync when the gate changes.

Validation, 2026-12-04 Asia/Ho_Chi_Minh: on HEAD
`f4bdd9778690311b2c112b207a17feb6fe5ef60f` with an unstaged change in
`hosts/laptop/storage.nix`, `./scripts/validate-release.sh --results
/tmp/insta-nix-validation-20261204.json` exited 1. The result report and
`/tmp/insta-nix-validation-20261204.log` record the details. Static validation
failed in `tests/shell/inventory.bats` test 36: the fixture supplies `/dev/null`,
a character device, to `check-live-ancestry`, which fails at the earlier block
device check rather than producing the expected current-Live-media message.
The other 47 shell tests passed. Both laptop builds, both existing installer VM
derivations, all three orchestration VM derivations, and runtime/Restic checks
reported PASS; Nix may have reused cached VM results, so this does not by itself
prove fresh VM execution. `git diff --check` and `git diff --cached --check`
both exited 0. The gate reported `dirty-or-unavailable`; it is not evidence for
an immutable release. Hardware acceptance was NOT RUN. Repair the fixture with
a meaningful Live-media ancestry test and rerun validation; do not weaken the
production block-device check or claim the full gate passed.

Follow-up on 2026-12-04: corrected the non-block-device shell fixture and
added a separate VM assertion using a disposable block device with a simulated
Live-root mount source. `./scripts/validate-release.sh --results
/tmp/insta-nix-validation-fix-20261204.json` exited 0 and reported all required
checks PASS. The modified orchestration storage VM was rebuilt and executed;
other Nix results may have been reused from cache. `git diff --check` exited 0.
The report says `dirty-or-unavailable`, so it is not evidence for an immutable
release. Owner hardware acceptance remains NOT RUN.

Every task starts as TODO. A00 was the first selected task and is marked DONE
after the acceptance checks in its handoff record below. A task is DONE only when
its required evidence exists and its acceptance criteria pass.

| Task | Depends on | Goal | Priority | Status |
|---|---|---|---|---|
| A00 | - | Baseline and status ledger | P0 | DONE |
| A01 | A00 | Unified validation and CI evidence | P0 | DONE |
| A02 | A00 | Read-only doctor and inventory | P1 | DONE |
| B01 | A00 | Declarative Flatpak manifest | P1 | DONE |
| B02 | B01 | Reconciliation tests and user/system services | P1 | DONE |
| B03 | A00 | External development tools manifest | P1 | DONE |
| B04 | A00 | Optional LLM model manifest | P2 | DONE |
| C01 | A00 | Encrypted secret interface and recovery | P1 | DONE |
| C02 | C01, A02 | Backup policy and scheduled service | P1 | DONE (historical synthetic evidence; production enrollment pending) |
| C03 | C02 | Consistent application snapshots | P1 | DONE (historical synthetic evidence; application enrollment pending) |
| C04 | C03 | Integrity/restore drills and retention | P1 | DONE (historical synthetic evidence; production enrollment pending) |
| D01 | A01, A02 | Immutable machine inventory and release contract | P1 | DONE (synthetic; production publication blocked) |
| D02 | D01, C01 | Verified release packaging/publishing | P1 | DONE (synthetic; production publishing blocked on O06 + trust-anchor/signing-key enrollment) |
| D03 | D01, C01 | Custom recovery ISO | P1 | DONE (synthetic; production enrollment and publication blocked) |
| D04 | D02, D03 | Resumable installation orchestration | P1 | DONE (disposable-VM acceptance; actual recovery ISO/release-builder integration, production enrollment and physical acceptance outstanding) |
| D05 | D04, B02, B03, C04 | First boot and staged restore | P1 | IN_PROGRESS |
| E01 | A01 | Scheduled dependency PRs | P2 | IN_PROGRESS (workflow and local fixtures in place; hosted token and PR validation pending) |
| E02 | D02, A02, C04 | Controlled deployment and rollback | P1 | IN_PROGRESS (controller and watchdog fixtures in place; remote disconnect and boot rollback acceptance pending) |
| E03 | E02 | Drift checks and known-good retention | P2 | IN_PROGRESS (doctor, monitoring and retention fixtures in place; approved root rotation and artifact enrollment pending) |
| F01 | A02, B02, B03, C04, D05, E01, E02 | Unified CLI | P2 | IN_PROGRESS (packaged dispatcher and mocked checks in place; remaining dispatch acceptance pending) |
| F02 | F01, B04, E03 | Final lifecycle E2E and runbooks | P1 | IN_PROGRESS (runbook in place; actual recovery ISO, release builder, and lifecycle acceptance pending) |

Ledger reconciliation, 2026-12-03: C02–C04 previously remained TODO in this
table despite their DONE implementation records and synthetic test results
below. The table now reflects those records, without claiming that their tests
were rerun against the current tree or that production services are enrolled.
A01's DONE entry likewise records historical local validation; hosted CI for
the current exact release revision is not established. Entries marked DONE are
task records, not evidence that the current dirty tree passes the release gate.

D04 implementation notes, 2026-12-03 (subsequently validated): post-reboot
verification now includes a
read-only check of the approved disk, root/ESP mounts, and Vault identity
before and after SSH verification. New fixture cases cover mismatched disk and
Vault serials and an identity change after SSH. These latest changes are
**NOT TESTED**; validation is deferred until the current implementation batch
is ready, as requested by the owner. A controller without local visibility of
the target disk is not supported; actual recovery ISO/release-builder E2E and
other D04 acceptance cases remain outstanding. No live disk changes or reboot
were performed.

Further untested D04 changes: SSH verification now checks the operation-bound
inventory digest and the disk/Vault identity on the connected target as well as
the local checks. Fixtures were extended for incorrect remote identity, digest,
shell quoting and full disk during install retry. The VM fixture now also fills
its disposable target filesystem, checks failure, removes its own filler file,
and retries without formatting; it has not yet been executed.
The install postcondition also checks each registered closure path against
the target Nix database and parses the boot entry's exact init option. New
positive and negative fixtures for these checks are likewise NOT RUN.
SSH boot verification was further extended to require a clean target checkout
at the bound release commit before invoking its scripts. Fixtures for a wrong
commit and a modified checkout are added but remain NOT RUN.
`laptop-base` now includes jq, which the booted inventory check needs; its
configuration fixture checks for both jq and Git. SSH Git inspection permits
the fixed root-owned checkout as a safe directory for an unprivileged approved
SSH user. These latest changes and the required profile builds are NOT RUN.
The phase CLI's stale "not implemented" messages were corrected: preflight
and resume report an incomplete installation and identify the next explicit
action. A fixture for resume output was added but is NOT RUN.
An additional unrun journal fixture reopens and verifies the durable state at
both boundaries of every phase. This checks persistence only; it does not by
itself demonstrate power-loss recovery of external disk or network effects.
The storage VM fixture now creates a duplicate root UUID on a third disposable
disk and asserts the production mounted-disk check rejects it in both disk
attachment orders. This new case is NOT RUN.
Journal and lock opens now use nonblocking mode before validating that the
files are private regular files, preventing a substituted FIFO from hanging
status or phase execution. FIFO rejection fixtures are added and NOT RUN.
An unrun journal fixture also injects failures before atomic replacement and
checks that the prior state remains readable and the temporary file is removed.
Another unrun fixture covers directory fsync failure after replacement: the
caller receives an error and a stale expected state cannot overwrite the newly
visible journal. It does not claim persistence across actual power loss.
The orchestration boot VM now uses a synthetic unprivileged SSH operator and
denies root login, matching the target SSH policy. It also attempts a denied
root connection; both attachment-order scenarios remain NOT RUN after this
change.
The D04 report check now also requires both laptop profile identifiers,
matching the release gate's report. A missing-profile fixture was added; this
change is NOT RUN and does not fix the separate standalone D02 verifier issue.
Vault safety now fails closed when `lsblk` cannot inspect its mount/swap state;
the storage VM contains an injected read failure to exercise this. Neither the
fix nor its fixture has been run.

Consolidated validation on 2026-12-03 (UTC) executed the previously NOT TESTED
items above as one batch, followed by a targeted rerun after one fixture-only
fix. The exact command sequence and results are recorded at the end of the D04
section. No controller behavior changed during testing.

Next eligible task: **D05 - First boot and staged restore**; D03/D04 production
controller enrollment, actual recovery ISO/release-builder integration and
owner-operated physical acceptance remain pending. See
[`TODO.md`](./TODO.md) for the consolidated remaining-work list.

### D04 — Resumable installation orchestration (complete; disposable-VM acceptance)

Base: `e6043e4d3cf317c0220ab3578ee8b7ebdb705bf5`. Reviewed D01 inventory,
signed release verification and existing installer checks. Added
`docs/automation/INSTALL-ORCHESTRATION.md` with the phase, durability, resume
and authorization contract. Added an initial read-only `install/orchestrate.sh`
plan/status interface; apply and resume explicitly fail without side effects.
No mutating orchestration, journal writer, reboot/reconnect, VM fixture or
acceptance evidence exists yet. Tests: NOT RUN; validation is deferred until
the larger implementation is ready, at the owner's request. Required owner
inputs include trusted release and SSH host identities, approved backup and
production disk inventory. No live system or device was changed.

Follow-up: added `install/orchestration_state.py` with a strictly validated,
owner-only locked journal, atomic fsync/rename, immutable release and hardware
binding, sequential phase transitions and operation-bound prepare approval.
Resume cannot start or mark an interrupted prepare complete. Added disposable
unit fixtures in `tests/test_orchestration_state.py` for malformed state,
locking, symlinks, identity changes and destructive-transition rejection.
These files are not yet wired to the controller, and tests are NOT RUN pending
the larger implementation. The code does not itself prove staging separation
or external postconditions; its future caller must perform those checks.

Further D04 work: added `install/orchestration_checks.py` and fixture cases in
`tests/test_orchestration_checks.py`. The helper rejects unsafe manifest paths,
pins inventory and operation identity, invokes the existing signed-release
verifier, requires the full release-gate check set in the signed report, and
checks physical staging separation for both bundle and journal locations via
the existing inventory script. These helpers are not yet integrated or run;
the caller must revalidate at point of use and protect against replacement of
artifacts during verification/use. The underlying D02 verifier's validation
predicate accepts a report with no required checks; this D04 helper rejects
that case, but D02 itself still needs a separate fix and regression test.
`scripts/verify-release.sh` is currently untracked, so Git-flake builds do
not include it until intended source files are staged; no source has been
staged for these incomplete D04 changes.

Additional D04 work: connected `--apply` to a bounded, read-only preflight
controller in `install/orchestrate.py`: it checks the externally pinned signed
release and staging, creates a locked journal, records each preflight phase,
revalidates evidence and invokes only the existing `--preflight` installer
mode. It exits nonzero after preflight because disk preparation, installation,
reboot and resume are not implemented. Added mocked controller fixtures in
`tests/test_orchestration_controller.py`; no real disk operations are executed
by those fixtures. The new controller and tests remain NOT RUN. Existing staged
and untracked source must be handled before Nix-flake evaluation. This is not an
authorization to run preflight or installation against the physical laptop.

Additional D04 work: implemented an unexposed preparation function requiring
an interactive approval bound to operation UUID, disk serial and manifest digest,
then retaining the installer's separate interactive confirmation. It journals
the start before invoking the installer and checks the resulting GPT, partition
types and UUIDs, disk identity and protected Vault before recording completion.
Added positive and negative partition-layout fixtures and mocked approval and
failed-preparation/no-retry fixtures. None have been run or exposed as a CLI
operation; mount, install, reconnect and resume remain incomplete. The helper
must receive the authenticated inventory identity and revalidate all external
state; it is not itself permission to format a physical disk.

Additional D04 work: added unexposed mounted-target and installed-system
postcondition helpers plus a draft install step. The checks require the exact
mount set and filesystem roots, block-device identities, GPT layout and target
ancestry, then check closure requisites, clean source revision and a matching
systemd-boot entry after installation. Added synthetic mount and mocked
controller fixtures. These paths have NOT RUN, and do not mount devices.
Automatic safe mounting, interruption recovery, reboot/reconnect and final
integration remain incomplete; the preparation and install functions are not
exposed as CLI actions.

Additional D04 work: added `install/orchestration_remote.py` with bounded SSH
reconnect, independently pinned known-hosts data, strict host-key checking,
no password or agent forwarding, and a fixed remote release/service check.
The journal binding now includes the endpoint, host-key file digest, remote
metadata path and timeout. Added mocked network fixtures; no network or reboot
was attempted. This helper and updated journal schema are NOT RUN and not yet
integrated. The controller still needs a sound authority model for a journal
stored on a separate controller when the target disk is no longer locally
visible after reboot; treating the earlier journal check as current physical
separation evidence would be unsafe.

D04 fixture batch: `PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s
tests -p 'orchestration-*-test.py'` returned 5 with zero tests discovered due to
the filenames. After a direct combined run passed 24 tests, renamed the four
fixtures for standard discovery. `PYTHONDONTWRITEBYTECODE=1 python3 -m unittest
discover -s tests -p 'test_orchestration_*.py'` returned 0 (24 tests). These
are synthetic/mocked checks only; they do not prove real ISO install,
interruption recovery across every phase, secure publication, target SSH or
Vault preservation. The preparation, mount and install paths remain unexposed,
resume and reconnect integration remain incomplete, and the full release gate
has not been rerun with these untracked files included.

Further D04 work bound the signing trust-anchor digest and signer identity into
the immutable journal and added unexposed reconciliation for interrupted mount
and install phases. Those phases can advance only after their respective fresh
postcondition checks; reconciliation never formats, mounts or installs.
`PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s tests -p
'test_orchestration_*.py'` returned 0 (25 synthetic/mocked tests). Partial-mount
continuation, CLI integration, reboot/reconnect authority across hosts, the
disposable VM orchestration scenario and full release validation remain open.

Integrated the D04 Python fixtures into the flake as
`checks.x86_64-linux.orchestration-fixtures`, staged the intended new D04 files
and the existing D02 verifier so Git-flake evaluation includes them, and kept
the controller's destructive operations unexposed. `./scripts/validate-release.sh
--results /tmp/insta-nix-d04-validation.json` returned 0 on the dirty tracked
source. The orchestration derivation log reports 25 tests passed; the release
gate also reports static checks, both laptop builds, existing VM derivations,
and runtime/Restic checks passed. At least one existing VM test ran in QEMU;
cache reuse for other outputs is possible. These results do not cover a D04
end-to-end VM install, do not authenticate an immutable promoted commit, and
do not complete the unimplemented D04 CLI/resume/reconnect behavior.

Additional D04 work adds an unexposed read-only resume path for interrupted
plan, release and preflight phases. It rechecks the signed inputs and reruns
preflight without invoking preparation; a failed recheck is journaled.
`PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s tests -p
'test_orchestration_*.py'` returned 0 (27 synthetic/mocked tests). The full
release gate has not been rerun after this update. Destructive CLI integration,
partial-mount continuation, remote reconnect integration and the D04 VM test
remain incomplete.

`--resume` now exposes only the safe revalidation/reconciliation paths: it
does not format, mount, install or reboot, and returns nonzero while the full
installation controller is incomplete. The D04 fixture suite returned 0 (29
tests) after that change. Afterwards, replaced the permissive status reader
with strict journal validation that does not create a lock, and added a new
status fixture; that subsequent change is NOT RUN. Full release and disposable
VM orchestration validation remain open.

Added `tests/orchestration-storage.nix` and the flake output
`orchestration-storage-test`. It boots disposable UEFI VMs with both attachment
orders, builds GPT/ext4/FAT filesystems on virtual disks, passes actual `lsblk`
JSON to the D04 layout checker, rejects a changed UUID, and verifies the Vault
sentinel. First `nix build --no-link --no-update-lock-file --no-write-lock-file
-L .#orchestration-storage-test` returned 1 because the test guest lacked the
module in its Nix store. After adding it to `system.extraDependencies`,
`nix build --no-link --no-update-lock-file --no-write-lock-file
.#orchestration-storage-test` returned 0 and both VM orders executed. Build
log: `/nix/store/17r6q4j7wdh49v8kzbqh65271900nm08-vm-test-run-orchestration-storage.drv`.
This exercises layout inspection, not the full D04 controller, installer or
recovery ISO. Full release validation after this addition remains NOT RUN.

Extended the disposable storage VM test to create the intended root, ESP and
read-only Vault mounts, validate actual `findmnt` output, and reject an extra
tmpfs mount in both attachment orders. `nix build --no-link
--no-update-lock-file --no-write-lock-file .#orchestration-storage-test`
returned 0; log derivation
`/nix/store/p1qg5v44vldjk3nysrilxi3ss3ir4qfa-vm-test-run-orchestration-storage.drv`.
This tests mount-snapshot validation, not `verify_mounts` end to end or D04
controller execution. The full release gate after these changes remains NOT RUN.

Extended the VM scenario again to call the actual `verify_mounts` function with
fixture inventory and the real inventory script on both disk attachment orders.
The first build returned 1 because the guest lacked a separately referenced
store copy of `inventory.sh`; using the existing installer-directory dependency
fixed it. `nix build --no-link --no-update-lock-file --no-write-lock-file
.#orchestration-storage-test` then returned 0; VM test log derivation:
`/nix/store/m02w8qj7m6ixj5sczz8f9zfsb06542b6-vm-test-run-orchestration-storage.drv`.
The wrong-extra-mount test is rejected by snapshot validation; the full
controller, signed-release path in the VM, and release gate remain unverified.

Extended `orchestration-storage-test` to exercise the full `verify_prepared`
path on the disposable GPT disks, including the existing by-id, serial,
duplicate UUID, mounted/swap/holder and Vault identity checks. `nix build
--no-link --no-update-lock-file --no-write-lock-file
.#orchestration-storage-test` returned 0 with both attachment orders; log
derivation `/nix/store/qbmhlzm2yjmk38lh5w7c47j5kclr4kn7-vm-test-run-orchestration-storage.drv`.
The VM still does not invoke the controller's preparation or resume commands;
full orchestration and the release gate remain to be validated.

Added negative VM cases to the same storage test. In both attachment orders,
the real prepared-disk check rejects a wrong serial with `disk serial does not
match` and rejects a mounted target with `mounted or used as swap`; the test
asserts both the nonzero result and the expected diagnostic. `nix build
--no-link --no-update-lock-file --no-write-lock-file
.#orchestration-storage-test` returned 0; log derivation
`/nix/store/85rd8w20lz0haf6whdbk6j2a42jm6iw7-vm-test-run-orchestration-storage.drv`.
No physical disk was touched. Full controller E2E and the release gate remain
NOT RUN after this update.

The disposable storage VM test now simulates an interrupted preparation using
the real journal and calls `reconcile_preparation` against the prepared virtual
disks and real inventory checks in both attachment orders. Release verification
and the inventory script location are fixture-injected, so this is not a signed
release or full controller E2E. `nix build --no-link --no-update-lock-file
--no-write-lock-file .#orchestration-storage-test` returned 0; log derivation
`/nix/store/jlvcah3j66vj083044d95i3l5rc17fnz-vm-test-run-orchestration-storage.drv`.
Vault sentinel checks passed. Full release validation after this change remains
NOT RUN; no physical disk was touched.

Recovery integration: explicitly added Python to the ISO, included a non-mutating
`--dry-run` alias for the D04 plan, and checked the controller and verifier
files from the running recovery fixture. `./scripts/validate-release.sh
--results /tmp/insta-nix-d04-latest.json` returned 0 on dirty tracked source;
its static gate includes the D04 fixtures, with possible cache reuse for Nix
outputs. `./tests/recovery-iso-test.sh` returned 0: fixture ISO SHA-256
`85721a13f8c48d776413521a60db92052075851f66f92f45809da3ac88db90a1`,
network SSH/tool and dry-run checks passed, offline boot reached login and the
virtual sentinel remained unchanged. This fixture uses an ephemeral public key;
it is not an owner-enrolled production image. D04 full installation, resume,
reconnect integration and full VM acceptance remain incomplete.

Corrected a D04/D02 integration mismatch: `laptop-base` releases use the
shared `laptop` host inventory, but the signed verifier previously required
the inventory profile to equal the release profile. The verifier now permits
only the explicit `laptop-base` release / `laptop` inventory / `laptop` host
combination; other mismatches remain rejected. A signed fixture covers the
shared inventory and a separately signed wrong-host negative case. `nix build
--no-link --no-update-lock-file --no-write-lock-file -L
.#checks.x86_64-linux.orchestration-fixtures` returned 0 (34 tests), including
the real SSH signature verifier. Full release validation after this edit and
an actual immutable laptop-base release remain NOT RUN.

Release-evidence correction discovered during D04 integration: the gate had
accepted an arbitrary `--commit` even for modified source. Explicit commit mode
now requires the checked-out SHA and a clean tree, including untracked files,
and checks again before writing its report. Ordinary dirty-tree validation can
still pass locally but records `dirty-or-unavailable`, so its report cannot be
mistaken for immutable-commit evidence. Added fixture cases for wrong SHA,
tracked modifications and untracked files. The first release gate returned 1
because the fixture copy inherited read-only Nix-store permissions; after fixing
the fixture, `./scripts/validate-release.sh --results
/tmp/insta-nix-provenance-validation-final.json` returned 0. Its report contains
`commit: dirty-or-unavailable` and `overall: pass`. Both laptop builds, existing
VM derivations and runtime/Restic checks passed; cache reuse is possible. This
does not validate a clean promoted commit or complete D04.

D04 tag compatibility: the journal formerly accepted `stable-*` but rejected
`release-stable-*`, the tag convention used by the D02 publication workflow.
It now accepts both explicit stable conventions while the signed verifier
continues to require the exact operator-supplied tag. Updated the signed fixture
to use `release-stable-fixture` and added invalid-tag cases. `nix build --no-link
--no-update-lock-file --no-write-lock-file -L
.#checks.x86_64-linux.orchestration-fixtures` returned 0 (35 tests). No real
tag or release was created; full release validation after this edit is NOT RUN.

D04 CLI integration: exposed distinct `--prepare`, `--mount`, and `--install`
phase commands alongside preflight-only `--apply` and inspection-only `--resume`.
Preparation retains operation-bound interactive approval and the installer's
independent serial confirmation. Each phase returns nonzero even after a phase
success because reboot, reconnect and handoff are incomplete; JSON records the
phase result. Updated the D04 contract and added dispatch fixtures. `nix build
--no-link --no-update-lock-file --no-write-lock-file -L
.#checks.x86_64-linux.orchestration-fixtures` returned 0 (36 tests). These are
mocked/synthetic fixtures; the exposed mutating phases have NOT been exercised
end to end in a disposable VM and must not be used for a physical install on
this evidence. No disk mutation or reboot was performed on the host. Full
release validation after this change remains NOT RUN.

Added `tests/orchestration-e2e.nix` and `.#orchestration-e2e` as a separate
disposable UEFI VM scenario based on the existing installer fixture. It prepares
the virtual disk using the existing installer, simulates an interrupted prepare
journal, then invokes real reconciliation, mount and installation functions,
reboots the guest and verifies the installed base and Vault sentinel. The GPT
dump, filesystem UUIDs and a root filesystem sentinel remained unchanged across
reconciliation and installation. `nix build --no-link --no-update-lock-file
--no-write-lock-file .#orchestration-e2e` returned 0; log derivation
`/nix/store/zl0l6jl33v4vdmxsbbch179942vmz0rk-vm-test-run-orchestration-e2e.drv`.
The test uses a synthetic ISO marker, synthetic release metadata and injected
release verification; it does not exercise the interactive D04 preparation
function, actual recovery ISO, signed release, strict remote reconnect or both
disk attachment orders. Those and the full release gate remain open.

Extended `orchestration-e2e` to invoke the D04 preparation function itself in
the disposable guest. The fixture supplies the operation approval and existing
installer serial confirmation, injects a failure after the installer returns,
then calls real reconciliation, mount and install functions. The partition
table, filesystem identities and root sentinel survive the resume; the guest
reboots and verifies the Vault sentinel and base release. `nix build --no-link
--no-update-lock-file --no-write-lock-file .#orchestration-e2e` returned 0;
log derivation `/nix/store/rzbc90pl0p7z2g6dpm8y244ry3srz08v-vm-test-run-orchestration-e2e.drv`.
The test injects release verification, uses an ISO marker rather than the real
recovery ISO, and mocks the terminal approval input; it tests one attachment
order and does not cover strict remote reconnect. It is not physical install
authorization. Full release validation after this update remains NOT RUN.

The D04 UEFI installation fixture now runs with both OS-first and Vault-first
virtual disk attachment orders. `nix build --no-link --no-update-lock-file
--no-write-lock-file .#orchestration-e2e .#orchestration-e2e-vault-first`
returned 0. Test derivation logs:
`/nix/store/rdzf3l0abywkylrraf8vhc6cfqrbra7q-vm-test-run-orchestration-e2e-system-first.drv`
and `/nix/store/7qzp33vrpvdrffz79pdkzckp2x83vfc3-vm-test-run-orchestration-e2e-vault-first.drv`.
Each exercised synthetic approval, interrupted preparation, reconciliation,
mount, installation, reboot, base verification and root/Vault sentinels. The
fixture still injects release verification, uses an ISO marker and does not
exercise strict remote reconnect; full D04 and release acceptance remain open.

Extended both disposable installation VM scenarios to use
`reconnect_and_verify` against the booted guest over loopback SSH, with the
guest's public host key obtained from its console and an independently generated
wrong key rejected. The fixture now includes the real installer scripts in its
synthetic Git bundle. `nix build --no-link --no-update-lock-file
--no-write-lock-file .#orchestration-e2e .#orchestration-e2e-vault-first`
returned 0; test logs are derivations
`/nix/store/jj1ix4wpj95j9vz6facyyzb197d2f23b-vm-test-run-orchestration-e2e-system-first.drv`
and `/nix/store/f03ad5nm9l47v5cka4v4lk6j7nlwhgss-vm-test-run-orchestration-e2e-vault-first.drv`.
This proves the helper's strict SSH check in an isolated loopback fixture, not
controller-to-target networking or reconnect journal integration. The ISO and
release signature are still synthetic/injected, and the full release gate has
not been rerun after this update.

Integrated `--verify-boot` with the D04 journal. It requires explicit
`--confirm-rebooted OPERATION_UUID`, revalidates release and local staging
separation, performs the strict pinned-SSH base verification, records retryable
reconnect/verify phases and reports workstation handoff. It never initiates a
reboot; remote-only controllers without local target-disk visibility remain
unsupported. `nix build --no-link --no-update-lock-file --no-write-lock-file
-L .#checks.x86_64-linux.orchestration-fixtures` returned 0 (37 tests),
including mocked wrong confirmation, SSH failure and retry. Integration of
this journal path in a disposable VM and full release validation are NOT RUN.

The two D04 disposable UEFI installation scenarios now retain the operation
journal on a separate virtual staging disk across reboot and call the actual
`verify_boot_after_reboot` journal path over strict loopback SSH. The host key
is generated at runtime inside the fixture and pinned in the operation binding;
the wrong-key check remains in the scenario. `nix build --no-link
--no-update-lock-file --no-write-lock-file .#orchestration-e2e
.#orchestration-e2e-vault-first` returned 0; logs are derivations
`/nix/store/4ds0h9c95d2gxc06fd4j80zj422p89bw-vm-test-run-orchestration-e2e-system-first.drv`
and `/nix/store/hj9q099b7x93ya0z3dbsqi25z7dwqkb7-vm-test-run-orchestration-e2e-vault-first.drv`.
Release signature and staging verification are fixture-injected, the SSH
connection is loopback rather than a separate controller, and the ISO is a
synthetic marker. Full D04 acceptance and the release gate remain NOT RUN.

The two D04 installation VM scenarios now generate a synthetic signing key at
runtime and use the actual signed-release verifier, approved inventory and
physical staging checks before and after reboot; only store paths are injected
for the test guest. The initial run failed because the minimal installed fixture
lacked `jq`; after adding it, `nix build --no-link --no-update-lock-file
--no-write-lock-file .#orchestration-e2e .#orchestration-e2e-vault-first`
returned 0. Test log derivations:
`/nix/store/5kjwrxwip8026gf6xysbbq8hhdriz4c6-vm-test-run-orchestration-e2e-system-first.drv`
and `/nix/store/4qj262y2l22g92009h68n9gj9csypziv-vm-test-run-orchestration-e2e-vault-first.drv`.
The test still uses a synthetic ISO marker, synthetic validation evidence and
loopback SSH; it does not prove actual release preparation, recovery ISO boot,
separate-controller networking or production enrollment. Full release gate
after this change remains NOT RUN.

Integrated the D04 storage VM and both installation attachment-order VMs as
mandatory release-gate checks; D04 signed-release validation now requires their
result IDs as well. `./scripts/validate-release.sh --results
/tmp/insta-nix-d04-vm-gate.json` returned 0: all required checks, including
`vm-orchestration-storage`, `vm-orchestration-system-first`, and
`vm-orchestration-vault-first`, passed. The report records
`commit: dirty-or-unavailable`; this is not immutable-release evidence. QEMU
VM execution was observed during the run, while Nix may reuse other outputs.
The D04 VM scenarios still use a synthetic ISO marker and synthetic release
validation report; separate-controller recovery and physical acceptance are
not proven.

Interrupted installation resume now checks the signed release and mounted
devices again. If installed-state checks already pass, it only reconciles the
journal; otherwise it retries the existing `--install-mounted` mode after fresh
checks. It never calls `--prepare-disk`. The disposable VMs inject an
interruption after importing the fixture closure and explicitly fail if resume
tries preparation; both root and Vault sentinels survive and the base reboots.
`nix build --no-link --no-update-lock-file --no-write-lock-file
.#checks.x86_64-linux.orchestration-fixtures .#orchestration-e2e
.#orchestration-e2e-vault-first` returned 0: 41 synthetic/unit tests and both
VM orders passed. VM log derivations:
`/nix/store/lqwm03787ndrz3z3sa42yh12kab3gb9l-vm-test-run-orchestration-e2e-system-first.drv`
and `/nix/store/zrlzd7p0hrds252hnvf9zhs08sc71k23-vm-test-run-orchestration-e2e-vault-first.drv`.
The scenarios use an ISO marker and synthetic release validation evidence;
full release gate after this change and owner physical acceptance remain NOT RUN.

Authorization interruption handling: an explicit new `--prepare` can reopen
an interrupted or failed authorization phase, but must revalidate the release,
rerun preflight and obtain fresh operation-specific approval. `--resume` cannot
perform this retry or start formatting; a journal already at `prepare` still
cannot re-enter preparation. `nix build --no-link --no-update-lock-file
--no-write-lock-file -L .#checks.x86_64-linux.orchestration-fixtures` returned
0 (45 tests), including approval rejection, retry and state-transition cases.
The full release gate and disposable VM run after this change remain NOT RUN.

Added a journal-boundary audit to the synthetic controller fixtures: automatic
resume rejects authorization, reconnect, verification and handoff failure
states without invoking an installer or SSH; already-completed preparation,
mount and installation phases are re-inspected without replaying an action.
`nix build --no-link --no-update-lock-file --no-write-lock-file -L
.#checks.x86_64-linux.orchestration-fixtures` returned 0 (47 tests). These are
mocked/synthetic cases, not proof of every power-loss boundary or full D04
acceptance. Full release validation after this update remains NOT RUN.

D04 plan improvement: `--plan` and `--dry-run` accept the full operation
arguments and display a JSON plan containing the target identity, release and
trust bindings, paths and pending checks. They do not read paths, inspect
devices, contact a target, create a journal, or grant approval. Invalid paths
are rejected. `nix build --no-link --no-update-lock-file --no-write-lock-file
-L .#checks.x86_64-linux.orchestration-fixtures` returned 0 (43 tests), including
checks for no inspection/write side effects and invalid paths. This is a plan,
not a verified release or install; the full release gate and physical
acceptance after the update remain NOT RUN.

Partial-mount resume: `--resume` now revalidates the signed inputs, disk/Vault
identity, GPT layout and all existing `/mnt` descendants. It accepts only the
exact root/ESP/Vault prefix and mounts only missing filesystems; it never
formats, installs, unmounts or reboots. Added fixture cases for incorrect,
duplicate and out-of-order mounts, and injected an interruption after mounting
root in both disposable installation VMs. `nix build --no-link
--no-update-lock-file --no-write-lock-file
.#checks.x86_64-linux.orchestration-fixtures .#orchestration-storage-test
.#orchestration-e2e .#orchestration-e2e-vault-first` returned 0. The fixture
derivation `/nix/store/3yrmai2a6by1z9ghb40vpcam1zcchigc-check-orchestration-fixtures.drv`
ran 38 tests; VM derivations were
`/nix/store/sy551gcy76pmrifl156cncmypsdqrakb-vm-test-run-orchestration-storage.drv`,
`/nix/store/74jic4f3fhimxb1n24qpgm09809g0kvz-vm-test-run-orchestration-e2e-system-first.drv`,
and `/nix/store/gp1042js3ayn2rzf0cqyc5xri6piap61-vm-test-run-orchestration-e2e-vault-first.drv`.
The VM release validation remains synthetic and the ISO is a marker; the full
release gate after this update and physical acceptance remain NOT RUN.

D04 disposable VM update: after simulated interrupted preparation and
reconciliation, `orchestration-storage-test` now runs the actual
`mount_prepared` phase and its journal, device, mount and Vault checks in both
attachment orders. Signed-release validation remains fixture-injected; no
installer, real host disk, reboot or remote target is involved. The initial
test build failed lint because of an unnecessary Python f-string; after fixing
it, `nix build --no-link --no-update-lock-file --no-write-lock-file
.#orchestration-storage-test` returned 0, log derivation
`/nix/store/ywkx1f1y719fwil9xj17ri2gkbknwsf6-vm-test-run-orchestration-storage.drv`.
Vault sentinel checks passed. Full preparation/install/reboot E2E, signed
release verification in that VM and the updated release gate remain NOT RUN.

Added a real signed-release fixture using disposable SSH signing keys and the
actual D02 verifier. It verifies a valid bundle and rejects tampered metadata,
wrong inventory and a correctly signed but incomplete validation report. The
first `nix build --no-link --no-update-lock-file --no-write-lock-file -L
.#checks.x86_64-linux.orchestration-fixtures` returned 1 because `/usr/bin/env`
in the verifier shebang is absent in the Nix sandbox. Invoking the script via
Bash fixed that failure; the same command then returned 0 with 32 tests. This
covers actual signatures, not the still-missing D04 VM install, full release
gate after this change, or production publication. No real keys were used.

Additional D04 work: drafted an unexposed mount phase that rejects existing or
unexpected mounts, checks prepared devices, creates only empty mountpoints,
and mounts Vault read-only with journal replay disabled. It never unmounts on
failure. Added an unexposed interrupted-preparation reconciliation path that
revalidates the signed release and inspects prepared disk/Vault state before
recording completion, without retrying formatting. Added mocked/synthetic
fixtures for conflicts and reconciliation. These changes are NOT RUN and
require review: safe handling of partially completed mounts, other interrupted
phases, reconnect, CLI integration and full VM coverage remain incomplete.

### D04 consolidated validation and completion (2026-12-03 UTC)

Ran the complete D04 batch as one command sequence. Evidence lives in
`/tmp/opencode/d04-batch-20261203T170051Z` (first pass) and
`/tmp/opencode/d04-rerun-20261203T171144Z` (targeted rerun), with per-command
logs and a `status.tsv` recording the exact command string, exit status and UTC
start/end times. The first pass found one test-fixture capacity defect: both
attachment-order installation VMs exhausted their 1 GiB disposable staging
disk while `nix-store --export` wrote the installed-system closure (`No space
left on device`, last write 22,200 bytes, exit 1). No controller, installer or
journal action ran in those failed setups. Increased only that disposable
staging image to 2 GiB in `tests/orchestration-e2e.nix`; the two VMs then
passed. No production code changed in response to the failure.

First pass, in order:

- `git diff --check` and `git diff --cached --check`: exit 0.
- `PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s tests -p
  'test_orchestration_*.py'`: exit 0; `Ran 59 tests ... OK`. These remain
  synthetic/mocked fixtures, not physical-install evidence.
- `nix build --no-link --print-out-paths --no-update-lock-file
  --no-write-lock-file
  .#nixosConfigurations.laptop-base.config.system.build.toplevel`: exit 0;
  output `/nix/store/kr19acxbx615vvlcbl0crhdpkgvlb12q-nixos-system-laptop-26.05.20261129.9aa1957`;
  12 derivations built, so this was not a pure cache hit.
- The same command for `.#nixosConfigurations.laptop...toplevel`: exit 0;
  output `/nix/store/s8q51izslxazpp58zg1rhmgvm9aj0cfn-nixos-system-laptop-26.05.20261129.9aa1957`;
  no derivations listed, consistent with cache reuse.
- `nix build --no-link --print-out-paths ... .#remote-install-storage-test`:
  exit 0; output
  `/nix/store/0gcd8l8rh3v5vc209rzvdgv8aiirx7p1-vm-test-run-remote-install-storage`;
  16 derivations built and QEMU ran from 17:01:13 to 17:03:00 UTC.
- `...#remote-install-e2e`: exit 0; output
  `/nix/store/xyz9x7mrf10lsjvjk4bwkrlxsj24j21g-vm-test-run-remote-install-e2e`;
  12 derivations built and QEMU ran from 17:03:00 to 17:04:50 UTC.
- `...#orchestration-storage-test`: exit 0; output
  `/nix/store/fvq2kxznw4h7qhy2j2ckz4nig4dawhks-vm-test-run-orchestration-storage`;
  16 derivations built and QEMU ran from 17:04:50 to 17:06:28 UTC.
- `...#orchestration-e2e`: exit 1 at fixture setup, tests never started. Failed
  derivation `/nix/store/2c9knii6smv97a47h4ly0ab8nih6gi8g-vm-test-run-orchestration-e2e-system-first.drv`.
- `...#orchestration-e2e-vault-first`: exit 1 for the same staging-disk
  capacity reason. Failed derivation
  `/nix/store/a7n8218mpf7jwmzadapl1qs75my56xp4-vm-test-run-orchestration-e2e-vault-first.drv`.
- `./scripts/validate.sh`: exit 0 on the first-pass tree; it built
  `check-deadnix`, `check-inventory`, `check-nixfmt`,
  `check-orchestration-fixtures` (59 tests), `check-shell-tests`,
  `check-shellcheck` and `check-statix`, then printed `all checks passed!` and
  `validation passed`.
- `./scripts/validate-release.sh --results
  /tmp/opencode/d04-batch-20261203T170051Z/release-validation.json`: exit 1
  only because the two orchestration VMs failed setup. All other required
  checks passed, including `static-validation`, both laptop builds,
  `vm-storage`, `vm-e2e`, `vm-orchestration-storage` and the runtime/Restic
  suite. The report recorded `commit: dirty-or-unavailable`.

Targeted rerun after `nixfmt --check tests/orchestration-e2e.nix` returned 0:

- `nix build --no-link --print-out-paths ... .#orchestration-e2e`: exit 0;
  output
  `/nix/store/4c88wb9chr30bwkn342vljbggl8w643h-vm-test-run-orchestration-e2e-system-first`;
  a new 5-derivation QEMU run from 17:11:44 to 17:13:56 UTC. Its `nix log`
  reports `test script finished in 122.77s`.
- `...#orchestration-e2e-vault-first`: exit 0; output
  `/nix/store/bgnsm68ra8yiyyj9xwh3lngicag5cac0-vm-test-run-orchestration-e2e-vault-first`;
  a new QEMU run from 17:13:56 to 17:16:12 UTC, `test script finished in
  125.82s`.
- `./scripts/validate-release.sh --results
  /tmp/opencode/d04-rerun-20261203T171144Z/release-validation.json`: exit 0
  from 17:16:12 to 17:17:56 UTC. The report has `schema: 1`, `overall: pass`,
  `commit: dirty-or-unavailable`, and every required check passing:
  `static-validation`, both laptop builds, `vm-storage`, `vm-e2e`,
  `vm-orchestration-storage`, `vm-orchestration-system-first`,
  `vm-orchestration-vault-first`, and the runtime/Restic checks. The optional
  `hardware-owner-acceptance` check remains `not-run`. The rerun reused the two
  just-built VM derivations from cache; their runtime execution is the fresh
  targeted run above, not the release-gate rerun.

This satisfies D04's disposable-VM acceptance contract: both attachment orders
preserve the Vault sentinel, resume without a second format, exercise strict
pinned SSH and the journal, and the release gate requires all three
orchestration VM result IDs plus both laptop profile identifiers. It does not
prove physical installation, booting the actual D03 recovery ISO, actual
release-builder publication, separate-controller networking, production
trust/enrollment, or owner hardware acceptance. The separate D02
`scripts/verify-release.sh` report weakness noted above also remains unfixed;
D04's own report validation required every mandatory check and both laptop
profiles and passed here. No live disk, host reboot, deployment or secret
access was performed.

## Handoff records

### D03 — Recovery ISO implementation and synthetic validation (2026-12-03)

Base commit: `e6043e4d3cf317c0220ab3578ee8b7ebdb705bf5`. The owner
approved using `/etc/nixos` and confirmed its existing changes belong to this
goal. Removed an unused module argument, grouped Nix attributes, and formatted
the recovery ISO module and synthetic key fixture to resolve static failures.

- `nix build --no-link --no-update-lock-file --no-write-lock-file .#checks.x86_64-linux.formatting .#checks.x86_64-linux.statix .#checks.x86_64-linux.deadnix`:
  exit 0 after the changes.
- `./scripts/validate-release.sh --results /tmp/insta-nix-goal-validation-after.json`:
  exit 0; required checks passed on the dirty Git flake source. Build outputs
  may have been reused; this is not evidence of fresh VM execution or of the
  untracked files, nor validation of the immutable HEAD as a release.
- At this point the earlier D03 test was NOT RUN because it used prohibited
  `--impure` and did not assert that offline boot succeeded. The later fixture
  run and its failure are recorded below. Production key enrollment, trusted
  publication, and owner physical acceptance remain unverified.
- Safety: no live disk writes, deployment, or secret enrollment performed.

Follow-up: replaced the impure ISO test with a pure temporary source fixture,
using an ephemeral controller public key and disposable VM disk. Added locked
QEMU/OVMF/image inspection outputs, recovery doctor and preflight entrypoints,
and recovery-image build/trust instructions. `./tests/recovery-iso-test.sh`
returned exit 1: fixture ISO SHA-256
`a14c5ade23f981d77cadbaa2d68d08007008c80b5d82bff823afd2230ef57601`;
network boot, authorized and rejected-key SSH attempts, tools, and preflight
passed; offline boot timed out in UEFI before reaching login. The attempted
password login used batch mode and does not independently prove the server's
password policy. The offline sentinel assertion did not run. Cleanup initially
failed on extracted read-only directories; the temporary fixture was manually
removed after making its files writable, and cleanup was amended (not yet
rerun). The fixture ISO is not a production image or a published artifact.
Image scanning covers extracted ISO files and SquashFS, not every compressed
or encoded payload. Release validation after these follow-up changes has not
been run.

Second fixture run `./tests/recovery-iso-test.sh` returned exit 1. Fixture ISO
SHA-256 `28add2e24c8a226c345a1f6bdcec6c6686bc368fc3cb143194dd44390c11baf9`.
Network boot and SSH checks passed, including server-advertised public-key-only
authentication. Selecting the ISO explicitly did not resolve the offline
UEFI timeout. The corrected cleanup removed the temporary fixture. Added QMP
status and sentinel diagnostics for a subsequent run; those edits and the
release gate are NOT RUN. The offline failure remains unresolved.

Diagnostic `python3 /tmp/d03-diagnose.py` used the second fixture ISO in
disposable QEMU guests; both the no-NIC and isolated-NIC cases reached a UEFI
boot entry and reported QMP `running` (exit 0). It intentionally stopped at
that point, so it does not establish that either guest reached login or explain
the earlier intermittent firmware stall. The test now frees its extracted ISO
and SquashFS fixture before booting to reduce tmpfs pressure; this change is
not yet validated. The diagnostic creates no persistent VM disk.

Third fixture run `./tests/recovery-iso-test.sh` returned exit 0. Fixture ISO
SHA-256 `d43da7bfd3a620cc81923532613e90083b9fb5889b7ca119f937dd1385024cb7`.
It scanned extracted ISO and SquashFS files for the synthetic marker, booted
the fixture in UEFI with networking, checked authorized and unauthorized SSH
keys and the advertised authentication methods, checked the recovery tools and
preflight rejection, and then booted without a NIC to a login prompt. The
disposable sentinel disk was unchanged after both boots. It cleaned up its
temporary fixture. This run does not prove why earlier boots stalled, prove
absence of arbitrary secrets in every compressed payload, build or publish the
production ISO, validate a trusted publication channel, or replace owner
physical acceptance. The full release gate after D03 changes remains NOT RUN.

Production-profile ISO build `nix build --no-link --no-update-lock-file
--no-write-lock-file --print-out-paths
.#nixosConfigurations.recovery-iso.config.system.build.isoImage` returned 0
on the dirty tracked source. Local artifact SHA-256:
`c8de4196b5ff2a6e4caa529774fd63ff5cdf393b9f71f5bfede9062a517c0c47`.
This is not a signed or published release, and the controller key list remains
empty. `./scripts/validate-release.sh --results
/tmp/insta-nix-d03-release-validation.json` returned 1: static validation
reported `flake.nix` was not formatted; laptop builds, VM derivations and
runtime/Restic checks passed. Applied `nixfmt flake.nix profiles/recovery-iso.nix`
afterward; validation of the formatted tree is NOT RUN. Cached builds may have
been reused. Owner physical acceptance and production enrollment remain open.

After formatting, `./scripts/validate-release.sh --results
/tmp/insta-nix-d03-release-validation-formatted.json` returned 0: static
validation, both laptop builds, both existing VM derivations, and the runtime
and Restic checks passed. The hardware check was not run. This is evidence for
the dirty tracked source, with possible Nix cache reuse; the release gate does
not execute the separate recovery ISO VM test. Production controller key,
trusted publication, and physical acceptance remain open.

### A00 - Baseline and task ledger

```text
Task: A00 - Baseline and task ledger
Status: DONE
Base commit: e6043e4d3cf317c0220ab3578ee8b7ebdb705bf5
Scope: docs/automation/STATUS.md only; record baseline, owner decisions,
  prerequisites, task states, and evidence provenance. No source or live-system
  behavior changed.
Owner decisions: O01-O10 recorded as PENDING; none were required to complete
  A00 and no values were fabricated.
Changes: created docs/automation/STATUS.md with the baseline record, preserved
  interfaces, owner-decision table, and all 21 task IDs with dependencies.
Tests:
  - git rev-parse HEAD => exit 0; e6043e4d3cf317c0220ab3578ee8b7ebdb705bf5
  - git rev-parse 'stable-2026.12.02^{commit}' => exit 0;
    e6043e4d3cf317c0220ab3578ee8b7ebdb705bf5
  - git tag -l => exit 0; stable-2026.12.02, v0.3.0
  - git status --short (at A00 start) => exit 0; only "?? goal.md"
  - git diff --check => exit 0; no output
  - grep -nE '[[:blank:]]+$' docs/automation/STATUS.md => exit 1;
    expected negative result, no trailing whitespace found
  - ./scripts/validate.sh => exit 0; output ended with "all checks passed!"
    and "validation passed"; log /tmp/opencode/a00-validate.log
Evidence: this file; /tmp/opencode/a00-validate.log.
Safety: no disk writes, formatting, rebuild, switch, reboot, deployment, tag,
  commit, push, secret access, or host inventory capture.
Limitations: the CI run and prior release validation are owner-provided
  historical evidence, not re-run by A00. Host inventory was not captured
  because owner permission was not granted. ./scripts/validate.sh evaluated
  the flake outputs and reported all checks passed, but A00 did not build the
  laptop closures or execute the VM tests; those gates belong to A01 and later
  tasks. Production enrollment remains pending for every task that requires an
  Oxx decision.
Production enrollment: pending owner input.
Next eligible task: A01 - Single validation contract.
```

### A01 - Single validation contract

```text
Task: A01 - Single validation contract
Status: DONE (local gate passed; hosted CI execution NOT RUN pending an
  authorized commit/push)
Date: 2026-12-02
Base commit: e6043e4d3cf317c0220ab3578ee8b7ebdb705bf5
Scope: unified release validation, reusable runtime/Restic smoke checks, CI
  wiring, and validation documentation. No system closure, installer, disk,
  secret, or deployment behavior changed.
Changes:
  - scripts/release-smoke.sh: new reusable mandatory smoke suite. It requires
    the laptop closure's tools on PATH, asserts the key tools resolve under
    /nix/store, exercises native-runtime loading, pip, Node, Rust and C++
    compile/link/execute, then runs Restic init, backup, check, snapshot lookup,
    staged restore and byte comparison. Results are written as JSON.
  - scripts/validate-release.sh: remains the single release entrypoint. It runs
    static validation, both laptop closures, both VM tests when /dev/kvm is
    usable, and the smoke suite with the laptop closure's sw/bin on PATH. It
    records per-check status, writes release-validation.json, and exits nonzero
    for any required fail or blocked check. Missing KVM is blocked, not skipped.
    An optional hardware-owner-acceptance check remains not-run.
  - .github/workflows/validation.yml: kept the fast static job and replaced the
    separate build and disk-safety jobs with one release-gate job that runs the
    same entrypoint, verifies the checkout SHA, prints the JSON, and uploads it
    with a pinned upload-artifact revision. Permissions remain contents: read;
    no release credentials are exposed to PR jobs and no release is automatic.
  - flake.nix: added scripts/release-smoke.sh to the shellcheck check.
  - .gitignore: ignore generated release-validation.json and release-smoke.json.
  - README.md and docs/guides/INSTALL.md: document the single gate, required
    checks, KVM blocking, JSON artifact, and optional hardware check.
Tests:
  - git diff --check => exit 0; no output.
  - git diff --cached --check => exit 0; no output.
  - ./scripts/validate.sh => exit 0; ended with "all checks passed!" and
    "validation passed"; log /tmp/opencode/a01-validate.log.
  - nix build --no-link .#checks.x86_64-linux.shellcheck => exit 0.
  - PATH=<laptop-closure>/sw/bin scripts/release-smoke.sh
    --results /tmp/opencode/a01-smoke.json --commit <HEAD> => exit 0; all 17
    required smoke checks passed; log /tmp/opencode/a01-smoke.log.
  - Failure injections: release-smoke.sh --inject-failure
    restic-byte-compare|cxx-execute|rust-execute|node-execute => each exit 1
    with overall fail; logs /tmp/opencode/a01-smoke-fail-*.log.
  - ./scripts/validate-release.sh => exit 0; 23 required checks passed and the
    optional hardware check was not-run; log
    /tmp/opencode/a01-release-final.log; artifact
    /etc/nixos/release-validation.json.
  - ./scripts/validate-release.sh --inject-failure cxx-execute
    --results /tmp/opencode/a01-release-fail.json => exit 1; overall fail with
    runtime-smoke and cxx-execute failing; log
    /tmp/opencode/a01-release-fail.log.
  - nix build --rebuild -L --no-link .#remote-install-storage-test => exit 0;
    live VM log ended with "test script finished in 74.25s"; log
    /tmp/opencode/a01-vm-storage-rebuild-L.log.
  - nix build --rebuild -L --no-link .#remote-install-e2e => exit 0; live VM log
    ended with "test script finished in 76.10s"; log
    /tmp/opencode/a01-vm-e2e-rebuild-L.log.
  - yq eval on .github/workflows/validation.yml => exit 0; workflow parses.
  - Scanned release-validation.json for user/host markers, home paths, the
    repository path, and fixture password strings => no matches.
Assumptions and limitations:
  - Hosted GitHub Actions execution was not run because committing and pushing
    are not authorized. The workflow invokes the same scripts that passed
    locally. Ubuntu-runner execution remains NOT RUN evidence, not PASS.
  - The VM tests were forced with --rebuild -L for runtime evidence. The full
    release gate then reused those realized outputs, so its vm-storage and
    vm-e2e checks record realization plus the earlier forced execution.
  - The missing-KVM branch was not exercised at runtime because /dev/kvm is
    available here; the code records both VM checks as blocked and sets a
    nonzero exit instead of silently skipping them.
  - release-validation.json and release-smoke.json are generated evidence and
    remain ignored by Git. The fixture password is a temporary test value, not
    a credential.
  - --inject-failure is a test-only fixture switch; normal gate runs do not set
    it.
Owner actions required:
  - Authorize a commit/push when the owner wants the hosted CI run recorded.
  - Authorize hardware acceptance separately before running any real-machine
    check.
Safety: no disk writes, formatting, system rebuild/switch, reboot, deployment,
  tag, commit, push, secret access, or hardware acceptance test. Only sandboxed
  VM test builds and temporary fixtures ran.
Production enrollment: not applicable to A01.
Next eligible task: A02 - Read-only doctor and inventory.
```

### A02 - Read-only doctor and inventory

```text
Task: A02 - Read-only doctor and inventory
Status: DONE
Base commit: e6043e4d3cf317c0220ab3578ee8b7ebdb705bf5
Scope: read-only host report and inventory; no system, mount, device, service,
  network, or credential changes.
Changes:
  - scripts/doctor.sh: profile-aware human and JSON (schema 1) report with
    per-check pass|warn|fail|unknown, timestamps, required/optional flags,
    exit 0/1/2 contract, and default redaction of hostname, UUIDs, mount
    sources, and swap paths.
  - tests/shell/doctor.bats: 15 fixture-based tests using a fake PATH and
    DOCTOR_ROOT; no real device, network, or service access.
  - docs/automation/DOCTOR.md: usage, profiles, checks, thresholds, backup
    contract, redaction, and monitoring boundary.
  - flake.nix: added scripts/doctor.sh to the shellcheck derivation.
  - README.md, docs/README.md: linked the doctor documentation.
Checks implemented:
  - root/ESP/Vault MAJ:MIN, UUID, and fstype against /etc/fstab.
  - root free bytes and inodes with configurable thresholds.
  - zram/swapfile policy per profile.
  - current, booted, and requested system paths with pending reboot/activation
    warnings.
  - failed system units (required) and failed user units (optional, unknown
    when the user bus is unavailable).
  - default route, resolver, SSH listener/authentication, and toolchain/runtime
    presence.
  - backup freshness via /var/lib/insta-nix/backup/status.json; absent status
    is optional unknown, malformed/stale status is required failure.
  - GPU render nodes and unprivileged SMART summary; permission denial is
    optional unknown and no sudo is attempted.
Inventory: JSON separates inventory.machine facts from inventory.policy read
  from /etc/fstab. Critical required unknown is never reported as pass.
Profiles: laptop requires Vault, zram/swapfile, SSH, and toolchain;
  laptop-base requires swapfile and SSH without GUI/toolchain requirements;
  minimal leaves those optional.
Tests:
  - bash -n scripts/doctor.sh => exit 0
  - nix build --no-link --no-write-lock-file
    .#checks.x86_64-linux.shellcheck => exit 0
  - nix build --no-link --no-write-lock-file
    .#checks.x86_64-linux.shell-tests => exit 0; doctor.bats 15/15 pass
  - ./scripts/doctor.sh => exit 0; auto-detected profile laptop; required
    failures 0; storage/swap/systemd/GPU pass; SSH warns that authorized_keys
    is absent (O01 pending); backup unknown (not enrolled); SMART unknown
    (unprivileged)
  - ./scripts/doctor.sh --json | jq -e
    '.schema == 1 and .profile == "laptop" and .summary.required_failures == 0'
    => exit 0
  - ./scripts/validate.sh => exit 0; all checks passed
  - nix build laptop and laptop-base toplevels => exit 0
  - git diff --check and git diff --cached --check => exit 0
Safety: no sudo, disk write, mount change, service change, network write,
  credential read, rebuild/switch, reboot, deployment, commit, or push.
Limitations:
  - Hosted CI was not run because commit/push is not authorized.
  - SMART health remains unknown without owner-approved privilege.
  - Backup remains unknown until C02 enrollment and status publication.
  - SSH authorized_keys warning remains until O01 owner input.
No duplicate monitor daemon was added; scheduled monitoring belongs to E03.
Next eligible task: B01 - Declarative Flatpak manifest.
```

### B01 - Declarative Flatpak manifest

```text
Task: B01 - Declarative Flatpak manifest
Status: DONE
Base commit: e6043e4d3cf317c0220ab3578ee8b7ebdb705bf5
Scope: declarative inventory only; no Flatpak installation, remote mutation,
  MIME change, or implicit scope inference.
Changes:
  - modules/applications/flatpak.nix: typed instaNix.flatpak options for
    remotes and apps. Each record carries id, scope, remote, branch,
    kind (app/runtime), enable, optional commit, and informational version.
    Validation covers Flatpak IDs, branch names, 64-hex commit pins,
    duplicate scope+id+branch records, unknown remotes, and the exact
    Flathub URL. The read-only manifest is also written to
    /etc/insta-nix/flatpak/manifest.json during the build.
  - profiles/workstation.nix: workstation-only import and inventory.
    Eleven user apps, Signal in system scope, and four optional KiCad
    runtime records disabled by default. Documented versions are
    informational; no commit pins are recorded.
  - tests/flatpak-inventory.nix and checks.x86_64-linux.flatpak-inventory:
    verify counts, scopes, disabled optional runtimes, null commits,
    remote URL, rejection of duplicate/invalid/unknown-remote records, and
    absence of the inventory from laptop-base and minimal.
  - docs/FLATPAK.md and modules/README.md: source-of-truth and ownership
    notes.
Inventory:
  - user: com.brave.Browser, com.discordapp.Discord,
    com.visualstudio.code, md.obsidian.Obsidian, no.mifi.losslesscut,
    org.zotero.Zotero, org.blender.Blender, org.freecad.FreeCAD,
    org.kicad.KiCad, org.librepcb.LibrePCB, org.openscad.OpenSCAD
  - system: org.signal.Signal
  - optional user runtimes (disabled): org.kicad.KiCad.Library.Footprints,
    org.kicad.KiCad.Library.Packages3D, org.kicad.KiCad.Library.Symbols,
    org.kicad.KiCad.Library.Templates
Remote: flathub -> https://dl.flathub.org/repo/flathub.flatpakrepo
Scope and MIME: explicit scope is retained per record; modules/desktop/mime.nix
  is unchanged.
No installs: no Flatpak package list or install unit was added. The current
  nixpkgs services.flatpak exposes enable/package/extraPortals only, so B02
  must provide the reconciliation wrapper and user/system services.
Tests:
  - nix build --no-link --no-write-lock-file
    .#checks.x86_64-linux.flatpak-inventory => exit 0
  - nix build --no-link --no-write-lock-file
    .#checks.x86_64-linux.formatting .#checks.x86_64-linux.statix
    .#checks.x86_64-linux.deadnix => exit 0
  - ./scripts/validate.sh => exit 0; all checks passed
  - nix build laptop, laptop-base, and minimal toplevels => exit 0
  - nix eval of the manifest => 16 records; 11 enabled user apps, one
    enabled system app, four disabled runtimes
  - nix eval of /etc/insta-nix/flatpak/manifest.json text | jq -e
    '.schema == 1 and (.apps | length) == 16' => exit 0
  - git diff --check and git diff --cached --check => exit 0
Safety: no Flatpak install/update/uninstall, remote add, sudo, MIME edit,
  rebuild/switch, reboot, deployment, commit, or push.
Limitations:
  - Optional KiCad runtimes remain disabled until availability and a
    compatible branch are verified.
  - No commit pins are recorded because none were verified.
  - Hosted CI was not run because commit/push is not authorized.
Next eligible task: B02 - Flatpak reconciliation and first-login integration.
```

### B02 - Flatpak reconciliation and first-login integration

```text
Task: B02 - Flatpak reconciliation and first-login integration
Status: DONE
Base commit: e6043e4d3cf317c0220ab3578ee8b7ebdb705bf5
Scope: reconciliation only; no real Flatpak install, update, uninstall, or
  remote mutation during tests or evaluation.
Changes:
  - modules/applications/assets/flatpak-reconcile.sh: reconciler with
    explicit --plan/--apply/--status and --user/--system. Refuses --user as
    root, requires a scope, and never infers it. Verifies configured remote
    URLs before mutation, installs only refs absent from the selected
    scope, verifies the result, and leaves unrelated refs/app data alone.
    Uses a per-scope lock, bounded retry (3 attempts, 5s initial delay,
    doubled up to 60s), and writes per-scope status JSON.
  - modules/applications/flatpak-reconcile.nix: reconciler package,
    manifest/state/retry options, system oneshot service and timer, and
    Home Manager user-module import when user apps exist.
  - modules/applications/flatpak-reconcile-home.nix: user oneshot service
    and timer with explicit HOME and XDG_STATE_HOME; runs only --user and
    never uses sudo.
  - profiles/workstation.nix: imports the reconcile module instead of the
    inventory module directly.
  - tests/fake-flatpak.sh: scope-aware fake that records argv and persists
    synthetic remotes/installs under FAKE_FLATPAK_STATE only.
  - tests/flatpak-reconcile-test.sh and tests/flatpak-reconcile.nix:
    13-case check covering empty/plan/apply/no-op, retention, unexpected
    remote URL, scope separation, install and remote-add failures, optional
    extensions, status, production manifest, locking, usage errors, and
    invalid manifests.
  - flake.nix: checks.x86_64-linux.flatpak-reconcile.
  - docs/FLATPAK.md and modules/README.md: CLI, service, status, and
    ownership documentation.
Behavior:
  - --plan lists missing remotes/refs and mismatches and never adds remotes
    or installs. --apply adds only approved missing remotes, then installs
    only missing approved refs for the selected scope, then re-verifies.
  - An existing remote with an unexpected URL exits 3 before mutation.
    Installed-origin mismatches exit 4 without changing anything.
  - Optional extensions are installed only when enabled in the manifest and
    available; disabled KiCad libraries remain untouched.
  - Exit codes: 0 success/plan/status, 1 manifest error, 2 usage, 3 remote
    identity blocked, 4 installed-origin mismatch, 5 network/install
    failure, 6 lock held.
  - Status JSON schema 1 records scope, result, exit code, timestamp,
    manifest, missing refs/remotes, mismatches, installed refs, and errors.
    System state: /var/lib/insta-nix/flatpak. User state:
    $XDG_STATE_HOME/insta-nix/flatpak.
  - System timer: OnBootSec=3min, OnUnitActiveSec=12h. User timer:
    OnStartupSec=2min, OnUnitActiveSec=12h. Both use RandomizedDelaySec=5min
    and have no Restart=, so network failure cannot fail switch, boot, or
    graphical session startup.
Tests:
  - nix build --no-link --no-write-lock-file
    .#checks.x86_64-linux.flatpak-reconcile => exit 0; all 13 cases passed
    ("flatpak reconcile tests passed").
  - nix build --no-link --no-write-lock-file for
    .#checks.x86_64-linux.shellcheck, .#checks.x86_64-linux.formatting,
    .#checks.x86_64-linux.statix, .#checks.x86_64-linux.deadnix,
    .#checks.x86_64-linux.shell-tests,
    .#checks.x86_64-linux.flatpak-inventory => exit 0.
  - ./scripts/validate.sh => exit 0; "validation passed".
  - nix build laptop, laptop-base, and minimal toplevels => exit 0.
  - nix eval of the generated unit attributes => user service
    ExecStart is "--user --apply" with explicit HOME and XDG_STATE_HOME;
    system service ExecStart is "--system --apply"; timers match the
    documented intervals.
  - git diff --check and git diff --cached --check => exit 0.
Safety: tests used only the fake executable under a temporary state
  directory. No real Flatpak install/update/uninstall/remote-add, no sudo,
  no rebuild/switch, no reboot, no deployment, no commit, and no push.
Limitations:
  - Real installation on the host remains owner-gated; no host app was
    changed by this task.
  - O07 (Flatpak update policy) remains pending; the reconciler therefore
    never updates installed refs.
  - Hosted CI was not run because commit/push is not authorized.
Next eligible task: B03 - External development and AI tools.
```

### B03 - External development and AI tools

```text
Task: B03 - External development and AI tools
Status: DONE
Base commit: e6043e4d3cf317c0220ab3578ee8b7ebdb705bf5
Scope: approved external uv/npm tools only; no real host install or tool
  execution during tests or evaluation. Production inventory stays empty
  until O08 owner selection.
Changes:
  - modules/applications/developer-tools.nix: typed instaNix.developerTools
    options, duplicate/package-shape assertions, schema-1 manifest,
    reconciler package, system package exposure, and conditional Home
    Manager import when at least one tool is enabled.
  - modules/applications/developer-tools-home.nix: user oneshot service and
    daily timer with explicit HOME and XDG_STATE_HOME. No system service and
    no sudo.
  - modules/applications/assets/developer-tools-reconcile.sh: --plan/--apply/
    --status reconciler. Refuses root, uses a user-owned prefix, installs
    exact uv/npm versions, records installed identity, skips correct tools,
    reports mismatches, requires --sync-mismatches to change them, applies
    scoped with-nix-runtime only per tool, bounds retries, locks, and writes
    status JSON. Never removes unmanaged tools.
  - tests/fake-developer-manager.sh: synthetic uv/npm test double with
    argv/env logging, version state, network-failure marker, and native
    extension marker. It never contacts a network or touches a real prefix.
  - tests/developer-tools-reconcile-test.sh and
    tests/developer-tools-reconcile.nix: 17 cases covering empty
    plan/apply, uv/npm install, uv/npm mismatch, network failure, missing
    manager, no privilege escalation, scoped runtime, native extension,
    status, lock, invalid/unsafe manifest, disabled record, unmanaged
    retention, and the production manifest.
  - tests/developer-tools.nix: asserts the default and production manifests
    are empty, rejects duplicate names, unsupported managers, non-exact
    versions, path-like uv packages, and malformed scoped npm packages;
    verifies disabled records retain documentation; verifies the reconciler
    is packaged and no user service/timer is imported for an empty manifest.
  - flake.nix: checks.x86_64-linux.developer-tools-manifest and
    developer-tools-reconcile.
  - scripts/release-smoke.sh: adds uv and npm to required tool paths,
    uv-version, npm-version, and a native-extension check that compiles a
    Node addon with cc against closure headers and loads it with node.
  - docs/DEVELOPER-TOOLS.md, docs/README.md, modules/README.md: inventory,
    CLI, service, status, safety, and ownership documentation.
Behavior:
  - Manifest schema 1, tools = [], until O08. A tool record is name, manager
    (uv/npm), package, exact version, runtime (none/nix), and enable. There
    is no command, script, URL, or token field.
  - Default prefix is $HOME/.local. uv uses
    <prefix>/share/uv/tools and <prefix>/bin; npm uses
    npm install --global --prefix <prefix> and
    <prefix>/lib/node_modules/<package>.
  - --plan and --status do not create the prefix or invoke a manager; only
    --apply creates the prefix. A second run is a no-op.
  - Exit codes: 0 success/plan/status, 1 manifest error, 2 usage/root,
    3 missing manager or runtime helper, 4 version mismatch, 5 network or
    install failure, 6 lock held.
  - Status JSON schema 1 records result, exit code, manifest, prefix,
    timestamp, missing, mismatches, installed, and errors. Default state is
    $XDG_STATE_HOME/insta-nix/developer-tools/status.json.
  - User timer: OnStartupSec=3min, OnUnitActiveSec=24h,
    RandomizedDelaySec=10min, no Restart=. It is not imported when the
    manifest is empty, so there is no periodic network activity.
  - codex-lb remains only a documented compatibility case; no package,
    source, or version was guessed.
Tests:
  - nix build --no-link --no-write-lock-file
    .#checks.x86_64-linux.developer-tools-manifest
    .#checks.x86_64-linux.developer-tools-reconcile => exit 0; all 17 cases
    passed.
  - nix build --no-link --no-write-lock-file for
    .#checks.x86_64-linux.shellcheck, .#checks.x86_64-linux.formatting,
    .#checks.x86_64-linux.statix, .#checks.x86_64-linux.deadnix,
    .#checks.x86_64-linux.shell-tests,
    .#checks.x86_64-linux.flatpak-inventory,
    .#checks.x86_64-linux.flatpak-reconcile => exit 0.
  - ./scripts/validate.sh => exit 0; "validation passed".
  - nix build laptop, laptop-base, and minimal toplevels => exit 0.
  - nix eval => production manifest is {"schema":1,"tools":[]};
    developer-tools-reconcile is in systemPackages; no user service or timer
    is imported while the manifest is empty.
  - PATH=<laptop closure>/sw/bin scripts/release-smoke.sh => PASS on all 20
    checks, including uv-version (uv 0.11.21), npm-version (11.19.1), and
    native-extension (compiled and loaded).
  - git diff --check and git diff --cached --check => exit 0.
Safety: tests used only fake managers under temporary user-owned paths. No
  real uv/npm install, no sudo, no host prefix mutation, no package-manager
  token or credential read, no Codex-LB server start, no rebuild/switch,
  reboot, deployment, commit, or push.
Limitations:
  - O08 remains pending, so production tools = [] and no real tool record is
    approved.
  - codex-lb cannot be enabled until its exact package source and version are
    owner-approved.
  - Hosted CI was not run because commit/push is not authorized.
Next eligible task: B04 - Optional LLM model inventory.
```

### B04 - Optional LLM model inventory

```text
Task: B04 - Optional LLM model inventory
Status: DONE
Base commit: e6043e4d3cf317c0220ab3578ee8b7ebdb705bf5
Scope: extend modules/system/llm and the existing llm-pull downloader; no
  second downloader and no real model download. Production inventory stays
  empty until O08 owner selection.
Changes:
  - modules/system/llm/options.nix: typed instaNix.llm inventory with
    modelRoot, manifestPath, read-only schema-1 manifest, pullPackage, and
    assertions for duplicate names/destinations/file paths and empty file
    sets. Repository, revision, SHA-256, destination, quantization, and
    relative path shapes are type-checked.
  - modules/system/llm/default.nix: writes
    /etc/insta-nix/llm/models.json, builds and exposes llm-pull, passes the
    default manifest/model root/Vault device, and adds gawk.
  - modules/system/llm/assets/llm-pull: retains legacy [--dry-run] <repo>
    [quant] mode with its SHA-256 verification, per-model lock, and Vault
    checks. Adds manifest --plan/--apply with --manifest PATH and optional
    --model NAME. Pins the 40-character revision, requires the exact
    file/shard set from metadata, verifies upstream LFS SHA-256 and size,
    never falls back to another quantization, canonicalizes Vault and
    destination paths, checks the target filesystem/device, preflights disk
    space, resumes via <file>.<revision>.part with curl -C -, publishes only
    after SHA/size verification, and never overwrites mismatches, removes
    unmanaged models, or downloads during evaluation/build/activation.
  - tests/fake-hf.sh: fake curl/df dispatch with HF metadata/payload fixtures,
    resume logging, corruption, failure, delay, and space hooks.
  - tests/llm-pull-manifest-test.sh and tests/llm-pull-manifest.nix: 21 cases
    covering plan, apply, sharded files, bad checksum, missing artifact,
    missing shard, wrong revision, missing upstream hash, full disk, Vault
    unmounted/wrong/alias, root symlink, resume, existing mismatch, retention,
    disabled/unknown models, no quantization fallback, concurrency, invalid
    manifests, metadata failure, and legacy dry-run/apply.
  - tests/llm-models.nix and flake.nix: option/manifest/assertion checks and
    the llm-models and llm-pull-manifest flake checks.
  - docs/guides/LOCAL_LLM.md, modules/README.md: manifest schema, explicit
    plan/apply workflow, Vault and exit-code semantics, and ownership.
Behavior:
  - Manifest schema 1: modelRoot plus models[] with name, repository,
    lowercase 40-hex revision, quantization, absolute destination under the
    root, files[] with path/64-hex sha256/positive size, and enable
    (default false).
  - Default manifest path /etc/insta-nix/llm/models.json; default model root
    /mnt/vault/lmstudio-models. Model records are disabled by default.
  - Manifest-mode exit codes: 0 success/plan, 1 metadata/network/checksum
    failure, 2 usage/manifest error, 3 Vault blocked, 4 insufficient space,
    5 existing file mismatch. Legacy mode keeps exit 1 for Vault failure.
  - Apply uses curl -fL --retry 3 -C - into a revision-scoped .part file,
    verifies size and SHA-256, then publishes. Existing unmanaged models are
    retained; mismatched files are reported, never replaced. A second apply
    is a no-op.
Tests:
  - nix build .#checks.x86_64-linux.llm-models => exit 0.
  - nix build .#checks.x86_64-linux.llm-pull-manifest => exit 0;
    "llm-pull manifest tests passed" (21 cases).
  - nix build .#checks.x86_64-linux.shellcheck, formatting, statix, deadnix,
    shell-tests => exit 0.
  - ./scripts/validate.sh => exit 0; "validation passed".
  - nix build laptop, laptop-base, and minimal toplevels => exit 0.
  - PATH=<laptop closure>/sw/bin scripts/release-smoke.sh => PASS on all 20
    checks (tool paths, runtime, Python/uv/npm/node/native extension/Rust/C++/
    Restic).
  - git diff --check and git diff --cached --check => exit 0.
Safety: tests used fake curl/df and temporary user-owned paths only. No real
  HuggingFace request, model download, Vault write, sudo, host model removal,
  rebuild/switch, reboot, deployment, commit, or push.
Limitations:
  - O08 remains pending, so production models = [] and no real model record is
    approved.
  - Nix sandbox builds run as nixbld and have no real /mnt/vault; Vault
    success paths are not exercised directly. Failure, wrong-device, alias,
    and symlink paths are covered with fake devices/mountpoints.
  - Full scripts/validate-release.sh was not run; KVM availability is
    uncertain and VM tests would be blocked and fail the gate.
  - Hosted CI was not run because commit/push is not authorized.
Next eligible task: C01 - Encrypted secret interface and recovery (O05
  backend choice pending).
```

### C01 - Encrypted secret interface and recovery

```text
Task: C01 - Encrypted secret interface and recovery
Status: DONE
Base commit: e6043e4d3cf317c0220ab3578ee8b7ebdb705bf5
Scope: add modules/system/secrets and docs/automation/SECRETS.md with exactly
  one pinned encrypted backend (sops-nix + age, O05). Production enrollment is
  disabled until the owner supplies an age identity/public recipient and
  approves the secret inventory.
Changes:
  - flake.nix: adds the pinned sops-nix input, imports the secrets module in
    the laptop/workstation profile path, and adds the secrets and
    secrets-runtime checks. flake.lock records revision
    d5abe5e53200ad48254e8e6bd95e6cef94e66577 with nixpkgs following the host
    input.
  - modules/system/secrets/options.nix: typed metadata-only interface
    (purpose, application, path, required, owner, group, mode, run path,
    optional sops file/key/format, restart units) and schema-1 metadata
    manifest. Rejects unsafe paths, unsupported purposes/modes, duplicate
    paths, and unwired password-hash paths. Modes allow only 0400/0440/0600/
    0640.
  - modules/system/secrets/default.nix: packages secret-check and
    sops-install-guard, writes /etc/insta-nix/secrets/manifest.json, and wires
    a password hash only when wire = true through /run/secrets-for-users/.
    No empty or hardcoded default password and no automatic password or SSH
    host-key change.
  - modules/system/secrets/sops.nix: maps the metadata to sops-nix, enforces
    age-only identity (sshKeyFile/sshKeyCmd/sshKeyPaths and GPG disabled),
    keeps sops-nix activation, and overrides the install unit with the
    boot-safe guard. enable defaults to false.
  - modules/system/secrets/assets/secret-check.sh: verifies selected consumer
    credentials exist as non-empty regular files with the declared
    owner/group/mode; never reads or prints contents. Exit 0 usable, 3 missing
    required, 4 metadata/type mismatch, 5 empty, 2 usage/manifest error.
  - modules/system/secrets/assets/sops-install-guard.sh: validates the age key
    path/permissions, manifest, and installer before invoking the pinned
    sops-install-secrets. Always exits 0 for ready/blocked/failed and writes
    metadata-only status; upstream output is discarded.
  - tests/secrets.nix: typed options, rejected modes/paths/purposes,
    duplicate paths, manifest shape, sops-nix mapping, age-only enforcement,
    password-hash wiring, and synthetic-marker absence from metadata.
  - tests/secrets-runtime.nix and tests/secrets-runtime-test.sh: real
    synthetic age/sops fixtures covering missing key, wrong permissions,
    empty key, invalid identity, malformed/missing/unencrypted sops files,
    guard blocked/ready/failed statuses, user-mode provisioning, rotation,
    off-device backup recovery, and the full secret-check matrix.
  - docs/automation/SECRETS.md, docs/README.md, modules/README.md: design,
    enrollment, bootstrap/runtime separation, rotation/revocation, blank-disk
    recovery, missing-credential boot behavior, interactive OAuth/MFA limits,
    tests, and module ownership.
  - profiles/workstation.nix: imports modules/system/secrets.
Behavior:
  - Backend: sops-nix + age only, approved as O05. No second backend or
    silent secret dependency fallback.
  - Nix options and the generated manifest contain metadata only. Decrypted
    credentials live under /run; wired password hashes under
    /run/secrets-for-users. The age private key is not in the repository, Nix
    store, Vault backup set, or public ISO.
  - Missing or failed decryption blocks only operations that call
    secret-check; evaluation/build and nondependent boot remain successful
    because the guard always exits 0 and records status.
  - Production defaults: enable = false, empty secret inventory,
    ageKeyFile = /var/lib/sops-nix/key.txt, status
    /run/insta-nix/secrets/status.json, sops format yaml, systemd activation
    on, boot protection on.
  - Enrollment, rotation/revocation, blank-disk recovery, and interactive
    OAuth/MFA procedures are documented in docs/automation/SECRETS.md; the
    owner must perform production enrollment.
Tests:
  - nix build --no-link .#checks.x86_64-linux.secrets
    .#checks.x86_64-linux.secrets-runtime => exit 0.
  - nix build --no-link .#checks.x86_64-linux.shellcheck,
    formatting, statix, deadnix => exit 0.
  - ./scripts/validate.sh => exit 0; "all checks passed!" and
    "validation passed".
  - nix build laptop, laptop-base, and minimal toplevels => exit 0.
  - PATH=<laptop closure>/sw/bin scripts/release-smoke.sh => PASS on all 20
    checks (tool paths, runtime, Python/uv/npm/node/native extension/Rust/C++/
    Restic init/backup/check/restore/byte-compare).
  - runtime tests produce real synthetic ciphertext with sops and age, verify
    the known synthetic marker is absent from logs, status files, manifests,
    ciphertext, and tools, and exercise the required missing-path,
    wrong-permission, invalid-identity, decryption-failure, rotation, and
    recovery fixtures.
  - git diff --check and git diff --cached --check => exit 0.
Safety: only synthetic age keys, ciphertext, and credential fixtures under
  temporary directories were used. No real secret, private key, token,
  password hash, or Wi-Fi PSK was read, printed, or stored in the repository.
  No rebuild/switch, reboot, deploy, disk operation, secret enrollment, commit,
  or push was performed.
Limitations:
  - Production C01 enrollment is BLOCKED: the owner must supply the age
    private-key location/public recipient and approve the real secret
    inventory. Production secrets remain [] and enable = false.
  - O03 (backup backend) remains pending; C02 is implemented with production
    disabled. O04 retention is resolved as tier B: 7 daily / 4 weekly / 1 monthly,
    weekly integrity check, quarterly restore drill.
  - Full scripts/validate-release.sh was not run; KVM availability is
    uncertain and blocked VM tests would fail the release gate.
  - Hosted GitHub Actions was not run because commit/push is not authorized.
Next eligible task at time of C01 handoff: C02; C02 is now implemented with
  production disabled pending O03 + C01 + owner enrollment.
```

### C02 — Scheduled production backup

```text
Status: DONE - implementation and synthetic validation; production activation remains disabled.
Task: C02 - Backup policy and scheduled service.
Implementation:
  - install/data.sh: preserves backup/check/restore; adds --exclude, --tag,
    --status, --json, --optional-source; canonical required/optional sources;
    root/Nix-store/Vault rejection; symlink/bind canonicalization; real mount
    and device/fstype checks; actual Vault identity; no tmpfs/root/Vault/missing
    local mount; local repository must exist; no auto-init; C01 password file;
    no interactive secrets; no embedded remote credentials; remote owner
    approval; pinned restic repository ID verification; bounded retries;
    flock overlap protection; schema-1 atomic status; top-level last_success;
    last successful snapshot; backend identity without credentials; failed
    attempts never advance success.
  - modules/system/backup/options.nix: typed disabled-by-default policy,
    explicit source allowlist and required/optional semantics, default
    exclusions, schedule/retry bounds, local/remote assertions, C01 assertion,
    tier-B retention record, non-secret manifest.
  - modules/system/backup/default.nix: packaged insta-nix-data; oneshot
    insta-nix-backup.service; daily Persistent timer; bounded FixedRandomDelay;
    no overlap; Nice/idle I/O; low-privilege settings; C01 sops ordering;
    structured JSON; no production auto-init.
  - profiles/workstation.nix: optional import, disabled placeholder, proposed
    non-secret source allowlist. profiles/recovery.nix: restore tools without
    scheduling production backup.
  - insta-nix-data and restic available in recovery; status path remains
    /var/lib/insta-nix/backup/status.json for doctor; tier B 7/4/1 recorded;
    no C02 production prune scheduling.
  - docs/automation/BACKUP.md; docs/README.md; modules/README.md.
  - flake checks backup and backup-runtime; synthetic tests
    tests/backup.nix, tests/backup-runtime.nix,
    tests/backup-runtime-test.sh.
  - release smoke uses test-only tmpfs/off-root fixture, temporary lock,
    explicit synthetic restic-init, no production policy relaxation.
Exact tests/results:
  - bash -n install/data.sh tests/backup-runtime-test.sh
    scripts/release-smoke.sh => exit 0.
  - shellcheck -x install/data.sh tests/backup-runtime-test.sh => exit 0.
  - nix build .#checks.x86_64-linux.backup
    .#checks.x86_64-linux.backup-runtime => exit 0.
  - nix build .#checks.x86_64-linux.shellcheck
    .#checks.x86_64-linux.shell-tests
    .#checks.x86_64-linux.statix .#checks.x86_64-linux.deadnix
    .#checks.x86_64-linux.formatting => exit 0.
  - nix build --no-link --no-update-lock-file --no-write-lock-file
    .#checks.x86_64-linux.backup .#checks.x86_64-linux.backup-runtime => 0.
  - ./scripts/validate.sh => all checks passed! validation passed
    (focused results recorded again after final changes).
  - nix build laptop, laptop-base, minimal toplevels => exit 0.
  - PATH=<laptop closure>/sw/bin scripts/release-smoke.sh
    --results /tmp/opencode/release-smoke.json => release smoke: PASS,
    20/20 checks, exit 0.
  - git diff --check and git diff --cached --check => exit 0.
  - Runtime coverage: wrong/missing Vault and aliases; wrong mount/device;
    root/Vault/tmpfs/symlink destinations; missing required; optional source;
    canonicalization; remote approval/unavailable/identity; embedded remote
    credential rejection; retries; overlap; success/failure status; preserved
    last success; stale status; no restic-init; no credential leakage.
    Stale/malformed doctor tests are in tests/shell/doctor.bats.
Safety: synthetic fixtures only; no plaintext credential is stored/printed.
  No real backup, restic init against production, enrollment, switch, restore,
  retention prune, disk operation, NAS access, secret enrollment, commit,
  or push. Production enable remains false; repository remains empty
  placeholder; no real source allowlist approval is inferred.
Blocked (production only, not C02 implementation):
  - O03 partial: home NAS offline; real repository address, independent
    recovery credentials, repository identity, expected NAS mount identity,
    and local/remote enrollment details require owner input.
  - C01 production enrollment blocked: owner must supply protected age key
    location/public recipient and approve real inventory; real restic-password
    provisioning through sops-nix remains required. No production C01 or
    backup activation is performed.
  - No production scheduling until O03 + C01 + explicit owner approval;
    no actual restic init/backup without separate owner authorization.
  - Full scripts/validate-release.sh not run; KVM availability uncertain.
  - Hosted CI not run; no commit/push authorization.
Next eligible task: C03 - Application-consistent snapshots; C04 retention,
  integrity, restore drills remains after C02; production C02 remains
  separately blocked on O03 + C01 + owner enrollment.

### C03 — Application-consistent snapshots

```text
Status: DONE - implementation and synthetic validation; no application is
  enrolled and production backup remains disabled.
Task: C03 - Application-consistent snapshots.
Implementation:
  - modules/system/backup/options.nix: typed instaNix.backup.applications
    inventory; required per-source consistency; explicit absolute source/DB;
    enabled=false; required vs optional; no secrets; no automatic quiesce;
    `applicationsManifestPath`; `appSnapshotPackage`.
  - modules/system/backup/assets/app-snapshot.sh: packaged
    insta-nix-app-snapshot prepare/backup/cleanup; restricted mode-0700 owned
    mktemp staging; safe canonicalization; no shell/eval; no source cleanup;
    no upstream app changes; required hook failure blocks; optional app omitted;
    unavailable app explicit; interruption cleanup; no payload/credential logs.
  - modules/system/backup/default.nix: generated non-secret applications
    manifest; scheduled service calls app-snapshot before insta-nix-data;
    `insta-nix-app-snapshot` available in system/recovery; app outputs added
    only after verification.
  - SQLite online backup using supported `sqlite3 -readonly ... .backup`,
    new output, `PRAGMA integrity_check == ok`; no main-DB-only copy; no
    `-wal`/`-shm`/`-journal` copying; no checkpoint truncation; no migration.
  - Atomic Note adapter (verified 0.1.0 pinned rofi-hub source, not SQLite):
    explicit `~/.atomic_tasks`, optional `.atomic_tasks.done`, shared app
    `flock`, recheck, no lock creation/source modification.
  - Screen Time adapter (verified 0.5.0 source and generated user service):
    explicit DB/home/state; no app restart; upstream `screen-time snapshot`
    native supported VACUUM INTO + integrity; no config secrets.
  - Codex-LB adapter (verified installed 1.24.0 source; no O08 production
    approval inferred): explicit SQLite DB; no codex-lb-db upgrade; no app
    restart; no `encryption.key`, `.env`, OAuth state, conversation archive,
    or other secrets automatically included.
  - Flatpak (verified 1.18.4 `.var/app`, explicit app ID): no generic live
    app-data copy; only owner-approved already-consistent safe export;
    app-specific SQLite requires app-native safe export or owner-approved
    quiesce/manual export. No app service interruption.
  - Other user state: explicit filesystem/custom/manual/SQLite adapters only;
    `consistency=quiesced` is not represented as automatic success.
  - docs/automation/APPLICATION-SNAPSHOTS.md; docs/README.md;
    modules/README.md; C02 BACKUP references retained.
Exact tests/results:
  - nix build .#checks.x86_64-linux.application-consistent-snapshots => exit 0.
  - nix build .#checks.x86_64-linux.backup
    .#checks.x86_64-linux.backup-runtime => exit 0.
  - nix build .#checks.x86_64-linux.shellcheck
    .#checks.x86_64-linux.statix .#checks.x86_64-linux.deadnix
    .#checks.x86_64-linux.formatting => exit 0.
  - ./scripts/validate.sh => all checks passed! validation passed,
    including C02 backup/backup-runtime + C03 application-consistent-snapshots,
    shellcheck/shell-tests/statix/deadnix/formatting and all hosts, exit 0.
  - nix build laptop toplevel => exit 0; all toplevels re-run in full gate.
  - bash -n app-snapshot.sh tests/application-snapshots-test.sh => exit 0.
  - shellcheck -x app-snapshot.sh tests/application-snapshots-test.sh => exit 0.
  - git diff --check and git diff --cached --check => exit 0.
  - Synthetic C03 coverage: SQLite WAL active BEGIN IMMEDIATE, uncommitted
    not included, committed known fixture survives staged restore, integrity,
    original DB/WAL unchanged; successful/failed export; unavailable app;
    optional explicit omission; required hook fails closed; Atomic Note;
    Screen Time; Flatpak; cleanup after SIGINT/interruption; source not removed.
Safety: no real app DB/service/data was read, modified, stopped, restarted,
  restored, or backed up. No upstream app modified. No production hook
  enabled. No plaintext credential, private key, token, Restic password,
  Wi-Fi secret, app secret, or secret-bearing output. No real enrollment,
  stop/start, service interruption, backup, restic init, NAS access, restore,
  retention prune, commit, or push. C03 does not implement C04 restorable
  Restic verification/retention.
Blocked/production-only:
  - O03 + C01 + explicit owner backup enrollment still block C02 production;
    production C03 requires explicitly selected applications, verified actual
    per-user paths/overrides, app-owned safe exports, and no secret review
    shortcuts. O08 does not approve Codex-LB production source/version.
  - Owner-approved stop/start is not enabled. Apps without safe online export
    remain manual-export/quiesced, not claimed consistent.
  - Full validate-release/hosted CI not run; no commit/push authorization.
Next eligible task: C04 - Retention, integrity checks, and restore drills;
  production C02/C03 remains blocked pending owner enrollment.
```

### C04 — Retention, integrity checks and restore drills

```text
Status: DONE - implementation and synthetic Restic validation; no production
  retention/pruning/check/restore-drill operation is enabled.
Task: C04 - Retention, integrity checks, and restore drills.
Implementation:
  - install/data.sh (restic 0.18.1 verified): preserve CLI; check now
    `restic check --read-data` full by default + independent atomic check
    status; optional verified `--read-data-subset` marks sampled/full=false
    and cannot authorize pruning; `retention-plan` actual `restic forget
    --dry-run --json`; `restore-drill` explicit ID + new staged target +
    `restic restore --verify`; no `latest`, no existing target, no live
    overwrite, no `--delete`, no upstream app changes.
  - new `prune` mode; never `forget --prune`, no `unsafe-allow-remove-all`,
    no `restic prune --unsafe-recover`; `restic forget` then `restic prune`,
    not scheduled, no automatic production pruning.
  - `restic check`, `restic snapshots`, `restic forget`, `restic prune`,
    `restic restore`, `restic cat config` capture output; no raw secrets or
    repository credentials/status logs; C01 `RESTIC_PASSWORD_FILE`, no
    `RESTIC_PASSWORD`, no embedded repository credentials.
  - retention `keep-last 1` + O04 tier B daily=7 weekly=4 monthly=1,
    `--group-by=host,paths`; `retention.prune=false` + `pruneApproved=false`;
    separate `retention-plan`; C04 monthly restore default; no invented 10/8/12.
  - shared `flock -n` backup/check/retention/prune; restic locks retained;
    no `--no-lock`; no overlapping; low I/O/Nice; oneshot.
  - prune requires Nix `retention.prune` + `retention.pruneApproved`, runtime
    `INSTA_NIX_BACKUP_PRUNE_APPROVED`, CLI `--approve-prune`, verified pinned
    repository ID, matching backup/check IDs, latest backup+full-check success,
    successful explicit snapshot, no failed/uncertain latest; dry-run first;
    immediate full `restic check --read-data`, post-prune `restic check`,
    preserved snapshot recheck; no prune on any unsafe condition.
  - module `insta-nix-backup-check` + `insta-nix-backup-check.timer` weekly;
    `insta-nix-restore-drill` + timer monthly; `insta-nix-restore-drill`
    package; Persistent + bounded FixedRandomDelay + no restart + shared lock;
    `checkStatusPath`, `restoreDrillStatusPath`, staging root, schedules.
  - scheduled restore drill reads independent backup + full-check status,
    verifies repository ID + snapshot, uses `mktemp`, no live restore,
    no service interruption, cleans only generated staging.
  - independent `last_success` backup/check/restore; `result` failure doesn't
    advance; `check_mode`, `full`, `snapshot_id`, `repository_id`, no secrets.
  - `scripts/doctor.sh`: backup-check + restore-drill; absent optional unknown;
    malformed/failed/stale/sampled required failure; `DOCTOR_*_AGE_*`.
  - `docs/automation/RETENTION-AND-RESTORE.md`, DOCTOR update,
    module/docs inventory; C02/C03 unchanged.
  - `tests/retention-and-restore-drills.nix` + synthetic actual-Restic test;
    `checks.x86_64-linux.retention-and-restore-drills`.
  - backup storage credentials + recovery key separately recoverable; not in
    restic repo/Nix/C01 output/status/artifact; no real key recorded.
Exact tests/results:
  - `nix build .#checks.x86_64-linux.retention-and-restore-drills` => exit 0.
  - `nix build .#checks.x86_64-linux.backup
    .#checks.x86_64-linux.backup-runtime => exit 0`.
  - `nix build .#checks.x86_64-linux.shell-tests
    .#checks.x86_64-linux.shellcheck => exit 0`.
  - `nix build .#checks.x86_64-linux.statix` => exit 0.
  - `./scripts/validate.sh` => `all checks passed! validation passed`,
    C01-C04 + shellcheck/shell-tests/formatting/statix/deadnix + hosts, exit 0.
  - `restic 0.18.1` `forget/check/restore/prune --help` inspected.
  - `scripts/release-smoke.sh` => `release smoke: PASS`, 20/20, exit 0.
  - `shellcheck -x install/data.sh ... restore-drill.sh doctor.sh test` => 0.
  - `nixfmt`, `git diff --check`, `git diff --cached --check` => exit 0.
  - Actual temporary Restic fixture 3 snapshots; tier-B dry-run unchanged;
    full check independent; `restic restore --verify`; known byte compare;
    wrong snapshot/destination rejected; no-prune failure matrix;
    fixture-only forget+prune; `keep-last 1`; post-prune integrity;
    latest snapshot retained; corrupt-pack check failure blocks prune.
  - synthetic no-secret/no-raw-output checks; no real service or production data.
Safety: only temporary synthetic repos/data/credentials. No production backup,
  production `restic init`, actual production `restic forget`/`restic prune`,
  check/restore-drill scheduling, app service stop/start, live restore, source
  cleanup, C01 enrollment, NAS access, secret recovery, retention prune,
  commit, or push. Production disabled. Full `validate-release`/hosted CI not run.
Blocked production-only: O03 + C01 + explicit owner enrollment; verified real
  backup repository + independent restic password/recovery key; explicit source
  approvals; explicit production prune policy + all runtime/CLI approvals;
  choose monthly vs quarterly restore schedule and sampled+full policy.
Next eligible task: D02 - Automated trusted release publishing; D01 production
  publication remains separately blocked on owner approval.
```

### D01 — Machine inventory and immutable contract

```text
Status: DONE - synthetic implementation/validation; production publication
  remains blocked; no disk mutation, production activation, secret enrollment,
  commit, or push.
Task: D01 - Machine inventory and immutable contract.
Implementation:
  - `hosts/laptop/inventory.nix`: single host-owned immutable inventory,
    schemaVersion=1, hostId=laptop, profile=laptop, architecture=x86_64-linux;
    exact current OS whole-disk /dev/disk/by-id + serial, root/ESP/Vault parent
    by-id identities; existing root ext4 UUID, ESP FAT volume UUID, Vault ext4
    UUID preserved; Vault physical by-id + serial; distinct OS/Vault disks;
    controller.publicKeyReference=hosts/laptop/ssh-keys.nix with no key material;
    network bootstrap Ethernet DHCP + separate Wi-Fi + no Wi-Fi secrets +
    host identity + no unauthenticated bootstrap; expected filesystems;
    noAutomaticDiskMutation=true; revalidateBeforeDiskMutation=true.
  - generated `hosts/laptop/hardware.nix` remains independent and unmodified;
    policy/inventory separate; existing root/ESP/Vault UUIDs unchanged; no
    `nixos-generate-config` invocation; no production controller key enrolled.
  - `lib/inventory.nix`: strict schema validator; safe token/path checks; no
    `/`, `..`, `.`, `//`, trailing/leading empty path components; exact by-id/
    by-uuid; valid ext4/FAT UUIDs; `schemaVersion==1`; no duplicate UUIDs or bindings; invalid IDs rejected; readOnly/swap rejection; no protected-Vault
    descendants; no key inclusion; no Wi-Fi secrets; no unauthenticated mode;
    no automatic mutation; require immediate revalidation.
  - `modules/system/inventory.nix`: read-only `instaNix.inventory`, no secrets;
    wired in `hosts/laptop/common.nix`; `hosts/laptop/storage.nix` consumes
    inventory rootFs/esp/vault, no duplicate UUID literals; existing mount
    semantics preserved (`noatime`, ESP masks, Vault nofail + 5s timeout,
    existing swap/zram unchanged).
  - `install/inventory.sh`: read-only fail-closed checks; canonical realpath +
    lsblk; exact `/dev/disk/by-id` whole-disk; serial recheck; not read-only;
    no mounted descendants; no swap; no holders; no active mappings; no
    duplicate filesystem/PARTUUID; no ambiguity; protected Vault excluded;
    current Live root/`/iso`/`/nix/store`/`/boot`/`/run/booted-system`
    ancestry rejected; no target aliases; exact inventory OS binding;
    protected Vault presence + serial + UUID + not target + not swap; no
    uncertainty accepted.
  - bundle staging: physically separate block-backed OS disk; not `/mnt` or
    below; no tmpfs/overlay/unknown; canonical realpath; OS target separation;
    staging checked in preflight/prepare/provision/install.
  - `preflight.sh`: retained read-only inspection + serial checks;
    safe inventory checks; no mutation.
  - `provision-disk.sh`: existing `ERASE <serial>` confirmation + `flock -n`;
    immediate fresh target/Vault/staging/mapping/serial checks before sfdisk,
    mkfs.fat, mkfs.ext4; no mounted/swap/holder/RO/ambiguous target; canonical
    partition discovery by PARTN + parent, no enumeration-order assumptions;
    no automatic disk mutation.
  - `prepare-release.sh`: inventory from Nix validated host; versioned
    `inventory.json`; selected inventory identity; safe staging; six-line
    `release` unchanged; `SHA256SUMS` backward-compatible + added inventory
    digest; closure/source preserved.
  - `install-release.sh`: external SHA256SUMS digest + strict checks; release
    checksum; optional authenticated inventory; six-line release unchanged;
    legacy no-sidecar releases retained; D01 `--prepare-disk` requires valid
    inventory; protected Vault + exact hardware binding; safe target; no extra
    mounts; immediate revalidation before nix-store/nixos-install/mkdir/
    mktemp/git/mv; serial + existing confirmation; no target mutation in
    preflight; `--verify` compatibility.
  - `install.sh` unchanged interface.
  - `tests/inventory.nix` + `tests/shell/inventory.bats`; check
    `checks.x86_64-linux.inventory`; shell tests; no physical formatting.
Exact tests/results:
  - `nix eval .#nixosConfigurations.laptop.config.instaNix.inventory` => 0.
  - `nix eval .#nixosConfigurations.laptop.config.fileSystems` => 0.
  - `nix build .#checks.x86_64-linux.inventory` => exit 0.
  - `nix build .#checks.x86_64-linux.inventory
    .#checks.x86_64-linux.statix` => exit 0.
  - `nix build .#checks.x86_64-linux.shell-tests
    .#checks.x86_64-linux.shellcheck` => exit 0.
  - `nix build .#packages.x86_64-linux.remote-install-storage-test
    .#packages.x86_64-linux.remote-install-e2e` => exit 0.
  - remote-install-storage VM: protected Vault both mounted and unmounted;
    serial mismatch; no swap; no mounted descendant; no holders; ordering;
    both VM tests passed.
  - synthetic tests: schema; duplicate IDs/UUIDs/bindings; wrong/absent Vault;
    target aliases; current Live media ancestry; staging on OS target;
    mismatch after preflight; serial mismatch; no physical formatting.
  - `./scripts/validate.sh` => `all checks passed! validation passed`, exit 0;
    includes inventory, C01-C04, shellcheck, shell-tests, formatting, statix,
    deadnix, hosts, both VM package evaluation; KVM VM tests separately
    passed.
  - `bash -n`, `shellcheck`, `nixfmt`, `git diff --check` => exit 0.
Safety: read-only current hardware inspection used; no physical formatting;
  no production disk mutation; no nixos-rebuild/switch; no production activation;
  no NAS; no production credentials/keys; no secret-bearing output; no C01-C04
  weakening; no generated hardware overwrite; no commit/push.
Blocked production-only: owner must approve publication of private machine
  metadata; owner-approved production controller key enrollment in
  `hosts/laptop/ssh-keys.nix`; publication; production enrollment; exact
  replacement UUIDs if owner requests replacement; C01/O03/C02-C04 separately
  blocked.
Next eligible task: D02 - Automated trusted release publishing; production
  D01 publication remains blocked pending owner approval.
```

### D02 — Automated trusted release publishing

```text
Status: DONE - synthetic implementation/validation; production publication
  blocked; no production upload, no tag creation, no production signing-key
  enrollment, no commit, no push, no production activation.
Task: D02 - Automated trusted release publishing.
Implementation:
  - `.github/workflows/release.yml`: trusted-release workflow; triggers ONLY
    approved stable tag `release-stable-*` OR owner-approved workflow_dispatch
    with exact lowercase 40-hex SHA; rejects pull_request, rejects main/master
    promotion; no automatic main promotion; no PR-triggered credentialed builds.
    tag verified `git rev-parse refs/tags/$TAG^{commit} == EXPECTED_SHA`;
    checked out exact `EXPECTED_SHA` with persist-credentials=false; locked
    flake inputs `--no-update-lock-file --no-write-lock-file`, require
    flake.lock; clean-tree requirement (`git status --porcelain` empty);
    same-SHA validation evidence `scripts/validate-release.sh --commit
    $EXPECTED_SHA` (no reuse of stale CI); no duplicate release
    (`! -e store/release-id`, publisher duplicate refusal, concurrency
    no cancel-in-progress); persistent self-hosted `release` builder group;
    `environment: release`; production `hosts/laptop/ssh-keys.nix` controller
    enrollment retained/REQUIRED (no weakening, no test-key fallback);
    synthetic approved fixture keys ONLY in `tests/release-publishing-test.sh`.
  - `install/prepare-release.sh` (D01 baseline retained): builds `laptop-base`
    AND `laptop` separately (caller + workflow) from locked inputs; new staging
    directory (`mkdir`, refuse existing); clean-checkout requirement; GC root
    `.build-root` retained during `nix-store --query --requisites` +
    `nix-store --export`, unlinked afterwards; closure completeness
    (requisites exported); six-line `release` unchanged (commit, host, system,
    root/ESP/Vault bindings); `SHA256SUMS` preserved + inventory.json added;
    source bundle kept (`git bundle create ... HEAD`, verified head); no
    private keys/secrets in output; no production publication.
  - `scripts/validate-release.sh`: same-SHA mandatory release gate;
    machine-readable `release-validation.json`; profile=laptop +
    profiles=[laptop-base, laptop]; architecture=x86_64-linux; overall=pass
    required by signed release verification; failure injection; no stale reuse.
  - versioned release metadata `release.json` schema=1; fields: schema,
    sourceRevision+commit, tag, hostProfile+profile, systemStorePath,
    inventoryBinding (D01 selected inventory identity), manifestDigest
    (SHA256SUMS sha256), validationReport (same-SHA passed evidence),
    architecture, artifactSize (closure.nar+source.bundle+release+
    inventory.json bytes), sourceBundle, release, inventory, manifest;
    plus `validation-report.json`.
  - authenticated signatures: approved OpenSSH ed25519 scheme (`ssh-keygen
    -Y sign` / `ssh-keygen -Y verify`, namespace `insta-nix-release`); signed
    `SHA256SUMS.sig` + `release.json.sig`; EXTERNAL out-of-band pinned trust
    anchor `--trust-anchor FILE` + `--trust-anchor-sha256` pin; key inside
    bundle NEVER trusted; no silent fallback after signature/schema/identity
    failure; production signing key/trust anchor enrollment owner work.
  - `scripts/verify-release.sh`: strict schema=1; strict sha256sum --check
    --strict; no symlinks; six-line release shape; commit/SHA match;
    tag match; profile match; architecture x86_64-linux match;
    inventory identity match vs inventory.json + optional --expected-inventory;
    root/ESP/Vault binding match; manifest digest external match;
    manifestDigest match; artifact size recomputed; same-SHA passed validation
    evidence required (embedded + standalone); no incomplete uploads;
    EXPLICIT LEGACY DIGEST-ONLY MODE `--legacy-digest-only --manifest-digest
    SHA256` documented for prior unsigned three-entry SHA256SUMS format;
    legacy never used as fallback in signed mode; never after
    signature/schema/identity failure.
  - `scripts/publish-release.sh`: verify-then-publish; owner
    `--approve-publish`; new unique release-id; no overwrite; duplicate/
    repeated publishing rejected; incomplete temporary upload refused; quota
    check (artifact size +10% vs df availability); signed complete artifact
    set re-verified after copy; no secret-like filenames/material; flock;
    atomic rename; completion marker `PUBLISHED` written LAST;
    previous known-good baseline preserved; never deletes baseline before
    successor verification; no baseline removal on failure; local fixture
    backend only in synthetic tests.
  - O06 remains PENDING: owner-approved persistent builder + artifact
    store/cache + backend + credentials + retention/quota + availability;
    production backend not configured; no production upload.
  - schema/compatibility: schema=1 versioned; existing six-line `release`,
    `SHA256SUMS`, `closure.nar`, `source.bundle`, legacy digest-only mode,
    and `install/install-release.sh` digest-only installation retained;
    `hosts/laptop/ssh-keys.nix` production controller enrollment retained
    (`[ ]` currently; required before production); no generated hardware
    facts rewritten; no production keys enrolled.
  - signed cache note: no signed cache used; release metadata + digest
    independently authenticated; if signed cache is used, metadata/digest
    must still be independently authenticated.
Tests: `tests/release-publishing-test.sh` synthetic; synthetic OpenSSH
  ed25519 keys only; local fixture backend; valid + tampered bundle; wrong
  digest/signature/key; wrong SHA/profile/architecture/inventory; wrong tag;
  missing file; incomplete upload; failed build/CI; duplicate + repeated
  publishing; explicit legacy prior format; no fallback; no production
  upload/tag. `nix build .#checks.x86_64-linux.shell-tests
  .#checks.x86_64-linux.shellcheck` => exit 0.
Exact tests/results:
  - `tests/release-publishing-test.sh` => D02 synthetic release-publishing
    tests passed.
  - `nix build .#checks.x86_64-linux.shell-tests
    .#checks.x86_64-linux.shellcheck` => exit 0.
  - `./scripts/validate.sh` => `all checks passed! validation passed`, exit 0.
  - `scripts/validate-release.sh --results ... --commit <SHA>` =>
    `release validation: PASS`; static-validation, build-laptop-base,
    build-laptop, vm-storage, vm-e2e, runtime-smoke + 18 runtime checks
    PASS; hardware-owner-acceptance NOT-RUN (optional); synthetic evidence
    only; no production publication claimed.
Safety: no production upload/tag/commit/push; no production publication;
  no production signing key; no real trust anchor enrolled; O06 PENDING;
  production `hosts/laptop/ssh-keys.nix` remains required + unchanged `[ ]`;
  no secrets printed/stored; C01-C04 + D01 safeguards retained; D01 immutable
  inventory preserved; no generated hardware rewrite; no production disk
  mutation/activation; no NAS.
Blocked production-only (O06 + owner enrollment): owner-approved persistent
  builder; artifact store/cache + backend; quota/retention/availability;
  least-privilege backend credentials; approved signature scheme;
  production signing key; external pinned trust anchor; production controller
  key enrollment in `hosts/laptop/ssh-keys.nix`; private-machine-metadata
  approval; exact tag owner approval; production CI/environment `release`
  configuration; no actual production release claimed.
Next eligible task: D03 - Custom recovery ISO; D02 production publishing
  remains blocked pending O06 + owner trust-anchor/signing-key enrollment;
  no production publication claimed.
```
