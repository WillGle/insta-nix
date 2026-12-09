# Insta-Nix

A small, verified NixOS setup for one AMD laptop and a recovery target.
Daily changes are fast; releases are checked, booted in a VM, and recoverable.

## Quick start

```bash
make install        # boot the NixOS minimal ISO first
make quick          # fast edit gate
make switch         # apply the laptop
insta-nix doctor    # read-only health check
```

## Commands

| Command | What it does |
|---|---|
| `make install` | Verified installer: partitions the target, verifies the release, and installs the base. |
| `make switch` | Apply the laptop configuration. |
| `make build` | Build the laptop closure. |
| `make build-all` | Build `laptop`, `laptop-base`, and `minimal`. |
| `make test` | Boot the test host in a VM. |
| `make diff` | Compare the next closure with the running system. |
| `make update` | Update flake inputs. |
| `make quick` | Diff, format/lint changed Nix, and evaluate all hosts. |
| `make check` | Full local validation. |
| `make release` | Release gate: closures, VM tests, runtime and Restic checks. |
| `make bench-startup` | Measure Fish and Neovim startup. |
| `make clean` | Remove build links and old generations. |

`make install` uses the verified release installer instead of a raw `disko`
wrapper. Disk identity, the release manifest, and first-boot checks are the
safety boundary. See [`docs/guides/INSTALL.md`](./docs/guides/INSTALL.md).

CI is split into three lanes:

- Pull request: static checks plus the base test host VM.
- Push to `main`, tag, or manual dispatch: the full release gate.
- Weekly/manual deep validation: first-boot, deployment, watchdog, monitor,
  known-good, Vault, lifecycle, and recovery ISO VMs.

## Daily loop

```bash
nix develop
make quick
make build
make switch
insta-nix doctor
```

The pre-commit hook runs `make quick`. Use `make check` before a release change
and `make release` on a clean commit before publishing.

Git flake commands only see tracked files. Run `git add` on a new source file
before `make quick` or `make build`.

## Design principles

- **Fast daily loop, strict release loop.** Do not use the release gate as the
  edit loop.
- **One primary machine, clear policy.** `hosts/laptop/` owns identity,
  composition, and policy. There is no shared workstation profile.
- **Measure performance.** Startup and resource budgets live in
  [`docs/guides/HARDWARE_BENCHMARK.md`](./docs/guides/HARDWARE_BENCHMARK.md).
  Fastfetch is opt-in as `ff`; Waybar polls on 10–30 second intervals.
- **Runtime is truth.** A build does not prove a service is running. Check the
  machine after switching.
- **Store-managed dotfiles.** Do not replace managed files with
  `mkOutOfStoreSymlink`.
- **Keep modules thin.** A host imports feature modules; a module owns its
  system side and wires its own Home Manager side.

## Performance baseline

Measured on the laptop:

| Metric | Result |
|---|---|
| Fish interactive startup | ~40 ms |
| Neovim headless startup | ~18 ms |

Fish uses `useBabelfish` to translate the NixOS environment once at build time
instead of spawning `fenv`/bash on every shell. Re-measure after `make switch`:

```bash
make bench-startup
```

## Layout

```text
/etc/nixos/
├── flake.nix
├── Makefile
├── install.sh
├── base/          # shared headless baseline
├── hosts/         # laptop, laptop-base, minimal, test
├── modules/       # cli, desktop, system
├── users/will/    # account and Home Manager identity
├── scripts/       # validation, benchmarks, insta-nix CLI
└── docs/          # guides and archive
```

`hosts/<host>/default.nix` owns the host. Modules own one feature. Assets stay
next to the module that uses them.

## Docs

- [Install](./docs/guides/INSTALL.md)
- [Host onboarding](./docs/guides/HOST_ONBOARDING.md)
- [Doctor](./docs/automation/DOCTOR.md)
- [Current status](./docs/automation/STATUS.md)
- [All docs](./docs/README.md)
