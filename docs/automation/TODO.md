# Remaining work

Updated: 2026-12-10

This is the current backlog. Keep this page short.

Rule: keep it simple. Reuse existing interfaces. Do not add a component when a
script or host policy already does the job.

## Current focus

- [x] Remove Fastfetch from interactive shell startup; expose `ff` instead.
- [x] Replace the previous login shell with Zsh; reuse the Starship prompt
      and the fzf/zoxide/direnv hooks.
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
      `personal` profile.
- [x] Remove the disabled first-boot, deployment, orchestration, and known-good
      stack from `install/` and its tests/docs.
- [x] Add `make install`, `make build-all`, and `make test` as thin Makefile
      entrypoints.
- [x] Add a disposable `test` host and a VM test for CI.
- [x] Audit user-session startup, Waybar polling, closure size, RAM, and boot
      time; record budgets and adjust polling intervals.
- [x] Split `shell`, `desktop`, `rofi-apps`, `flatpak`, and `developer-tools`
      into NixOS and Home Manager feature modules with per-feature checks.
- [x] Expose `lightworks`, `misterdownloadmanager`, and `surf` as flake
      packages; keep overlays for real overrides only.
- [x] Keep dotfiles store-managed; do not add `mkOutOfStoreSymlink`.

## Open work

### Release

- [ ] Rerun the full release gate on the current HEAD.
- [ ] Prove the hosted pull-request, release, and deep-validation workflows
      pass on the release checkout.
- [ ] Extend `test-host-vm` beyond the shared base to the laptop/will profile.

### Performance

- [ ] Extend the default startup baseline beyond Zsh and Neovim. Cover
      Starship, tmux, foot, and Yazi, then record the results in
      `docs/guides/HARDWARE_BENCHMARK.md`.

### E01 — Dependency candidates

- [ ] Prove a token-created update PR triggers hosted validation.
- [ ] Keep candidates lockfile-only, one input per PR, and never auto-merge.

### Owner inputs

- [ ] O01, O02, O03, O06, O07, O08, O09, O10 remain open.
      O04 and O05 are already decided.
