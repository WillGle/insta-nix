# Remaining work

Updated: 2026-12-10

This is the current backlog. The full historical checklist, acceptance
criteria, and evidence are in the
[archived TODO](../archive/TODO-2026-12-10.md). Keep this page short; move
superseded detail to the archive.

Hard rule: keep solutions simple, reuse existing interfaces, and do not add a
component when a script or host policy already covers the need.

## Current focus

- [x] Remove Fastfetch from interactive shell startup; expose `ff` instead.
- [x] Replace Fish `fenv` startup with build-time Babelfish translation.
- [x] Add the fast validation lane (`make quick`, pre-commit) without changing
      the release lane.
- [x] Add startup benchmarking (`make bench-startup`) and a recorded baseline.
- [x] Make `hosts/laptop/` the composition root and move backup/Flatpak policy
      next to the host.
- [x] Add a `nix develop` shell for editor and CLI tools.
- [x] Put `insta-nix` at the front of the README and make the Makefile delegate
      to it where an equivalent command exists.
- [x] Add `make install`, `make build-all`, and `make test` as thin Makefile
      entrypoints.
- [x] Add a disposable `test` host and a VM test for CI.
- [x] Audit user-session startup, Waybar polling, closure size, RAM, and boot
      time; record budgets and adjust polling intervals.
- [x] Keep dotfiles store-managed; do not add `mkOutOfStoreSymlink`.

## Open work

### CI

- [ ] Prove the hosted pull-request, release, and deep-validation workflows
      pass on the release checkout.
- [ ] Extend `test-host-vm` beyond the shared base to the laptop profile.

### D04 — Recovery and physical installation

- [ ] Run both attachment-order installs with the actual recovery ISO and
      release builder.
- [ ] Enroll production trust, signing key, SSH host identity, and operator
      account.
- [ ] Obtain owner physical install, reboot, reconnect, and Vault-sentinel
      acceptance.

### D05 — First boot and restore

- [ ] Complete production first-boot enrollment, approved restore, and
      acceptance.
- [ ] Keep the bootstrap OS usable when external services are unavailable.

### E01 — Dependency candidates

- [ ] Prove a token-created update PR triggers hosted validation.
- [ ] Keep candidates lockfile-only, one input per PR, and never auto-merge.

### E02 — Deployment and rollback

- [ ] Enroll the production controller and approved deployment policy.
- [ ] Prove health-gated deployment and verified rollback on the target.

### E03 — Retention and monitoring

- [ ] Protect the known-good generation and release artifacts with an approved
      GC root and retention plan.
- [ ] Finish theme retention and offline alert evidence.

### F02 — Lifecycle acceptance

- [ ] Run the combined lifecycle fixture with a signed release.
- [ ] Record owner physical acceptance or explicitly mark it NOT RUN.
- [ ] Keep runbooks current for install, backup, upgrade, and recovery.

### Owner inputs

- [ ] O01, O02, O03, O06, O07, O08, O09, O10 from the archived ledger.
      O04 and O05 are already decided.
