# Current status

Updated: 2026-12-10

This page is the short, current view. Detailed historical evidence is in the
[archived ledger](../archive/STATUS-2026-12-10.md). Do not treat an old
record as evidence for the current checkout.

## Current state

- The working tree is clean after the 2026-12-10 commit series. It is **not** a
  clean release revision until the release gate is rerun on this exact revision.
- The last recorded clean full release gate passed on commit
  `a4071ea336d29c66c853af9ca0309f1885e6106a` (static validation, both laptop
  closures, KVM VM tests, runtime smoke, and Restic checks). See the
  [archived ledger](../archive/STATUS-2026-12-10.md).
- A full gate on the pre-commit dirty worktree also passed all 29 required
  checks on 2026-12-10. It recorded `commit: dirty-or-unavailable`, so it is a
  development result, not clean release evidence. The result predates the
  current commits; rerun it before release.
- Production backup, release publishing, secrets enrollment, and physical
  installation remain disabled or unverified. The owner inputs in the archived
  ledger still apply.
- The daily loop is the fast lane: `make quick` (about 15 seconds on the
  laptop), then `make build`, `make switch`, and `insta-nix doctor`.
- The release lane is unchanged: `make release` or
  `./scripts/validate-release.sh`.
- CI runs static checks and the base test host VM on pull requests. Pushes to
  `main`, tags, and manual dispatches run the full release gate. Deep VM tests
  run weekly or by manual dispatch. A hosted run of the new split is still
  pending.
- The current startup/resource budget is recorded in
  [`../guides/HARDWARE_BENCHMARK.md`](../guides/HARDWARE_BENCHMARK.md).

## Open work

| Area | Remaining work |
|---|---|
| D04 | Real recovery-ISO install, strict controller SSH, owner physical reboot/acceptance |
| D05 | Production first-boot enrollment restore, approval, and acceptance |
| E01 | Hosted CI evidence for token-created dependency candidates |
| E02 | Production controller, approved deployment, rollback, and retention evidence |
| E03 | Approved known-good GC root, theme retention, offline alerts |
| F02 | Full lifecycle fixture, signed release, physical acceptance |
| O01–O03, O06–O10 | Owner policy, identity, repository, trust-anchor, and deployment decisions |

The detailed checklist is in [`TODO.md`](./TODO.md). Resolve owner inputs from
the archived ledger; do not guess missing identities or policy approvals.

## Verification log

Add only current, reproducible entries here. When an entry is superseded, move
the full evidence to the archive instead of growing this page.

| Date | Check | Result |
|---|---|---|
| 2026-12-10 | `make quick` after the fast-lane refactor | pass, ~20 s |
| 2026-12-10 | `make quick` on the committed tree | pass, ~15 s |
| 2026-12-10 | `make check` (full local validation) | pass, 2m14 s |
| 2026-12-10 | `make check` on the committed tree | pass, 1m46 s (cached checks) |
| 2026-12-10 | `make build` (laptop closure) | pass |
| 2026-12-10 | `make build` on the committed tree | pass, ~11 s |
| 2026-12-10 | fish startup before/after Fastfetch and Babelfish | 253.5 ms → 116.7 ms → 39.0 ms (hyperfine median, 10 runs) |
| 2026-12-10 | `test-host-vm` (test host boot) | pass |
| 2026-12-10 | `make build-all` (laptop, laptop-base, minimal) | pass |
| 2026-12-10 | Waybar/user-session audit | no login-critical app service; expensive module intervals increased |
| 2026-12-10 | Full release gate on the pre-commit dirty worktree | pass, 29/29 required; `commit: dirty-or-unavailable`; hardware acceptance not run |
| 2026-12-10 | First-boot restore unit tests | 74 pass; ENOTSUP xattrs treated as absent |
| 2026-12-10 | Workflow syntax (`actionlint`) | pass; CI split into PR, release, and deep lanes |

`make switch` was not run: it needs the owner's sudo password. The Fish
after-measurement uses the built system `/etc/fish` bind-mounted before switch;
the live shell still uses the previous configuration.
