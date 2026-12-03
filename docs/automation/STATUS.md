# Insta-Nix automation status

Single source of truth for lifecycle task evidence. Remaining work is
consolidated in [`TODO.md`](./TODO.md). Update this file after each task. Never
record secrets, credentials, private keys, full environment dumps, or
host-specific identifiers here.

## Quick summary

- Tasks through D04 are complete at the implementation level.
- Results are synthetic or VM-based unless a handoff record says otherwise.
- Production secrets, backup, publishing, and physical installation are **not**
  enabled.
- D05 is the next task.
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
| D05 | D04, B02, B03, C04 | First boot and staged restore | P1 | TODO |
| E01 | A01 | Scheduled dependency PRs | P2 | TODO |
| E02 | D02, A02, C04 | Controlled deployment and rollback | P1 | TODO |
| E03 | E02 | Drift checks and known-good retention | P2 | TODO |
| F01 | A02, B02, B03, C04, D05, E01, E02 | Unified CLI | P2 | TODO |
| F02 | F01, B04, E03 | Final lifecycle E2E and runbooks | P1 | TODO |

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
