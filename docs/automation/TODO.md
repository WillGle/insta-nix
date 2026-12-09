# Remaining work

Updated: 2026-12-10

This is the current backlog. Old details are in the
[archived TODO](../archive/TODO-2026-12-10.md). Keep this page short.

Rule: keep it simple. Reuse existing interfaces. Do not add a component when a
script or host policy already does the job.

## Current focus

- [x] Remove Fastfetch from interactive shell startup; expose `ff` instead.
- [x] Replace Fish `fenv` startup with build-time Babelfish translation.
- [x] Add the fast validation lane (`make quick`, pre-commit) without changing
      the release lane.
- [x] Add startup benchmarking (`make bench-startup`) and a recorded baseline.
- [x] Make `hosts/laptop/` the laptop composition root and move its backup
      policy next to the host.
- [x] Extract the shared full desktop/user stack to `modules/profiles/will`.
- [x] Add a `nix develop` shell for editor and CLI tools.
- [x] Make the Makefile the human interface and keep `insta-nix` as the
      low-level dispatcher.
- [x] Add the standard `make install-minimal` bootstrap and SSH key injection.
- [x] Formalize the two-stage flow: minimal bootstrap, then optional full
      `will` profile.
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
- [ ] Extend `test-host-vm` beyond the shared base to the laptop/will profile.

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
