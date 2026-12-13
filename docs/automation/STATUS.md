# Current status

Updated: 2026-12-10

This page shows the current state. Verification must be reproducible from this
checkout.

## Current state

- This is a development checkout. The current HEAD is unverified until the
  release gate runs on it.
- The last clean release gate passed on commit
  `a4071ea336d29c66c853af9ca0309f1885e6106a`. It covered static validation,
  both laptop closures, KVM VM tests, runtime smoke, and Restic checks.
- Local validation passes on this checkout. The release gate still needs a run
  on the current HEAD before release.
- `install/` keeps only the verified installer, release checks, inventory, and
  backup data tool. The disabled first-boot, deployment, orchestration, and
  known-good stack was removed with its tests and docs.
- The historical archive was removed; Git history keeps it.
- `shell`, `desktop`, `rofi-apps`, `flatpak`, and `developer-tools` are features
  with separate NixOS and Home Manager modules. The profile composes them; the
  flake exposes the modules and the app packages.
- Overlays are reserved for true overrides. `lightworks`,
  `misterdownloadmanager`, and `surf` are flake packages.
- Production backup, release publishing, secrets enrollment, and physical
  install are still disabled or unverified.
- Daily loop: `make quick` (about 20 seconds), `make build`, `make switch`, and
  `insta-nix doctor`.
- Standard install: install `minimal`, then keep it or switch to `personal`:
  `sudo nixos-rebuild switch --flake path:/etc/nixos#personal`.
- `personal` reuses the hardware config from `minimal`. It was evaluated and built,
  but not switched on real hardware.
- Release gate: `make release` or `./scripts/validate-release.sh`.
- CI: pull requests run static checks and the test host VM. Pushes to `main`,
  tags, and manual runs use the full release gate. Deep VM tests run weekly or
  manually for monitor, Vault, and the recovery ISO. A hosted run of the split
  is still pending.
- Startup and resource budgets are in
  [`../guides/HARDWARE_BENCHMARK.md`](../guides/HARDWARE_BENCHMARK.md).

## Open work

| Area | Remaining work |
|---|---|
| Release | Rerun the full release gate on the current HEAD |
| E01 | Hosted CI evidence for token-created dependency candidates |
| O01–O03, O06–O10 | Owner policy, identity, repository, trust-anchor, and deployment decisions |

The detailed checklist is in [`TODO.md`](./TODO.md). Do not guess missing
identities or policy approvals.

## Verification log

Add only current, reproducible entries here. Remove superseded entries instead
of growing this page.

| Date | Check | Result |
|---|---|---|
| 2026-12-10 | `make check` after the feature split | pass; 5 feature checks added to the gate |
| 2026-12-10 | `make build-all` after the feature split | pass: laptop, laptop-base, minimal, will |
| 2026-12-10 | `make test` after the feature split | pass |
| 2026-12-10 | Feature checks (`feature-shell`, `feature-desktop`, `feature-rofi-apps`, `feature-flatpak`, `feature-developer-tools`) | pass |
| 2026-12-10 | Flake package outputs (`lightworks`, `misterdownloadmanager`, `surf`) | evaluate |
| 2026-12-10 | `make quick` after the feature split | pass |
| 2026-12-10 | `make quick` after the tree cleanup | pass |
| 2026-12-10 | `make check` after the tree cleanup | pass, 6 flake checks; includes the synthetic release-publishing test |
| 2026-12-10 | `make build-all` after the tree cleanup | pass: laptop, laptop-base, minimal, will |
| 2026-12-10 | `make test` after the tree cleanup | pass |
| 2026-12-10 | `actionlint` after workflow cleanup | pass |
| 2026-12-10 | Docs link check | 0 broken |
| 2026-12-10 | Fish startup after Fastfetch removal and Babelfish | 253.5 ms → 116.7 ms → 39.0 ms (hyperfine median, 10 runs) |
| 2026-12-10 | Waybar/user-session audit | no login-critical app service; expensive module intervals increased |

`make switch` was not run: it needs the owner's sudo password. The Fish
measurement binds the built system `/etc/fish` over the live one; the live
shell still uses the previous configuration.
