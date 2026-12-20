# Insta-Nix

NixOS config for:

- one AMD laptop
- a small `minimal` install
- a shared `workspace` desktop
- a full `personal` desktop with personal apps
- a recovery ISO

Day-to-day changes are fast. Releases are checked in a VM and can be rolled
back.

## Portable workspace

The `workspace`, `personal`, and `laptop` hosts share the `modules/cli` and `modules/desktop`
module entry points. Together they configure Sway, Foot, Neovim, tmux, Zsh, and fzf. Will's personal apps are
declared in [the user package list](./modules/users/will/packages.nix).

## Quick start

From a checkout on a NixOS live ISO booted in UEFI mode:

```bash
# Warning: this wipes the selected disk.
sudo ./scripts/install-minimal.sh --host workspace /dev/disk/by-id/<target-disk>
```

Choose `--host personal` for the workspace plus Will's apps and services. Omitting
`--host` installs the console-first `minimal` host. See
[installation options](./docs/guides/INSTALL.md).

Daily loop on the laptop:

```bash
make quick
make switch
insta-nix doctor
```

`make install` is still the verified release installer.

## Commands

| Command | What it does |
|---|---|
| `make install` | Verified release installer. Partitions the disk, checks the release, and installs the base. |
| `make install-minimal disk=/dev/...` | Formats the target disk and installs the selected host. Pass `host=workspace` or `host=personal` to install a desktop. |
| `make switch` | Apply the laptop config. Use `HOST=personal` after a minimal install. |
| `make build` | Build the laptop closure. |
| `make build-all` | Build `laptop`, `laptop-base`, `minimal`, `workspace`, and `personal`. |
| `make test` | Boot the test host in a VM. |
| `make diff` | Compare the next closure with the running system. |
| `make update` | Update flake inputs. |
| `make quick` | Check the diff, format/lint changed Nix, and evaluate all hosts. |
| `make check` | Full local validation. |
| `make release` | Release gate: closures, VM tests, runtime and Restic checks. |
| `make bench-startup` | Measure Zsh and Neovim startup. |
| `make clean` | Remove build links and garbage-collect generations older than 14 days. |
| `make optimize` | Hard-link duplicate files in the Nix store. |

`make install` uses the verified release installer, not a raw `disko` wrapper.
Disk identity, the release manifest, and the inventory checks are the safety
boundary. See [`docs/guides/INSTALL.md`](./docs/guides/INSTALL.md).

CI has three lanes:

- Pull request: static checks and the base test host VM.
- Push to `main`, tag, or manual run: full release gate.
- Weekly or manual: deep VM tests for monitor, Vault, and the recovery ISO.

## New or remote machine

The standard install is `minimal`.

> **Warning: this wipes the disk.**
>
> - All partitions and data on the disk are deleted.
> - It creates a 512 MiB FAT32 ESP (label `ESP`) and an ext4 root (label
>   `nixos`) with the rest of the disk.
> - It formats both. No swap. No undo.
> - It asks you to type `ERASE <disk-serial>`. After that, it partitions,
>   formats, and installs without asking again.

```bash
curl -fsSL https://raw.githubusercontent.com/WillGle/insta-nix/main/scripts/install-minimal.sh \
  | sudo bash -s -- /dev/nvme0n1
```

It installs `minimal` and copies the repo to `/etc/nixos`. `minimal` is
console-first. SSH runs on port 2222 after you add a key to
`hosts/laptop/ssh-keys.nix`.

One-line install with a key:

```bash
curl -fsSL https://raw.githubusercontent.com/WillGle/insta-nix/main/scripts/install-minimal.sh \
  | sudo INSTA_NIX_SSH_KEY="$(cat ~/.ssh/id_ed25519.pub)" bash -s -- /dev/nvme0n1
```

After reboot, choose one:

- Keep `minimal` and configure it yourself.
- Switch to the full `personal` profile: desktop, Home Manager, and the shared
  app/tool set.

```bash
sudo nixos-rebuild switch --flake path:/etc/nixos#personal
```

`personal` reuses the hardware config from `minimal` and does not repartition the
disk. For custom hardware or policy, copy a host from `hosts/laptop`.

The desktop is built on the target, not on the live USB.

## Daily loop

```bash
nix develop
make quick
make build
make switch
insta-nix doctor
```

The pre-commit hook runs `make quick`. Run `make check` before a release change
and `make release` on a clean commit before publishing.

Git flake commands only see tracked files. Run `git add` on a new source file
before `make quick` or `make build`.

## Design principles

- **Fast daily loop, strict release loop.** Do not use the release gate as the
  edit loop.
- **One main machine, shared full profile.** `hosts/laptop/` owns the laptop's
  identity, hardware, and machine policy. The CLI and desktop modules provide
  the workspace. `modules/personal/` adds Will’s apps and services.
- **Measure performance.** Startup and resource budgets live in
  [`docs/guides/HARDWARE_BENCHMARK.md`](./docs/guides/HARDWARE_BENCHMARK.md).
  Fastfetch is opt-in as `ff`; Waybar polls every 10–30 seconds.
- **Test the running system.** A build does not prove a service works. Check the
  machine after switching.
- **Keep dotfiles in the Nix store.** Do not replace managed files with
  `mkOutOfStoreSymlink`.
- **Keep modules small.** A host imports a profile; a profile composes feature
  modules; a feature owns its NixOS and Home Manager sides separately.

## Performance baseline

Measured on the laptop:

| Metric | Result |
|---|---|
| Zsh interactive startup | ~136 ms (mean) |
| Neovim headless startup | ~53 ms (mean) |

Zsh startup includes autosuggestions, syntax highlighting, Starship, fzf,
zoxide, and direnv hooks. Re-measure after `make switch`:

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
├── hosts/         # laptop, laptop-base, minimal, workspace, personal, recovery ISO, test
├── install/       # verified release installer and backup data tool
├── modules/       # cli, desktop, features, profiles, system, users, lib
├── pkgs/          # packages and overlays
├── scripts/       # validation, benchmarks, insta-nix CLI
├── tests/         # unit, shell, and VM evidence
└── docs/          # guides and automation
```

`hosts/<host>/default.nix` owns the host. Modules own one feature. Assets stay
next to the module that uses them.

## Docs

- [Install](./docs/guides/INSTALL.md)
- [Architecture](./docs/ARCHITECTURE.md)
- [Host onboarding](./docs/guides/HOST_ONBOARDING.md)
- [Doctor](./docs/automation/DOCTOR.md)
- [Current status](./docs/automation/STATUS.md)
- [All docs](./docs/README.md)
