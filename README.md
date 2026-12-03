# Insta-Nix

A personal NixOS setup for an AMD laptop and a small UEFI install target.

## Start here

| I want to... | Read... |
|---|---|
| Install NixOS on a machine | [`docs/guides/INSTALL.md`](./docs/guides/INSTALL.md) |
| Add a new host | [`docs/guides/HOST_ONBOARDING.md`](./docs/guides/HOST_ONBOARDING.md) |
| Check the machine's health | [`docs/automation/DOCTOR.md`](./docs/automation/DOCTOR.md) |
| Find a document | [`docs/README.md`](./docs/README.md) |

## Hosts

- `laptop` — Sway desktop, Home Manager, local LLM tools, Waybar, and Rofi.
- `laptop-base` — small recovery system used to install the laptop over SSH.
- `minimal` — console-only NixOS for fresh installs and older hardware.

List all flake outputs:

```bash
nix flake show --no-write-lock-file git+file:///etc/nixos
```

## Install

Boot the NixOS Minimal ISO and install a prebuilt, verified release. The
[install guide](./docs/guides/INSTALL.md) covers the builder, disk checks, and
post-reboot checks.

## Check, build, and switch

Run the checks and build the laptop system:

```bash
make check
make build
```

The raw commands are:

```bash
./scripts/validate.sh
nix build --no-link --no-write-lock-file \
  git+file:///etc/nixos#nixosConfigurations.laptop.config.system.build.toplevel
```

`make` targets are `check`, `build`, `switch`, `diff`, `update`, and `clean`.

`scripts/validate.sh` runs:

- `git diff --check`
- `git diff --cached --check`
- `nix flake check` (formatting, statix, deadnix, shellcheck)

Apply a new system only after `check` and `build` pass:

```bash
sudo nixos-rebuild switch --flake git+file:///etc/nixos#laptop
```

After switching, check the services you changed. A successful build does not
prove that the new generation is running.

## Health check

`scripts/doctor.sh` is read-only. It reports machine health and compares the
live system with the storage policy in `/etc/fstab`.

```bash
./scripts/doctor.sh
./scripts/doctor.sh --json
```

See [`docs/automation/DOCTOR.md`](./docs/automation/DOCTOR.md) for profiles,
checks, exit codes, and redaction.

## Before you commit

Enable the repository hook once:

```bash
git config core.hooksPath .githooks
```

## Layout

```text
/etc/nixos/
├── flake.nix
├── Makefile
├── install.sh
├── install/disko.nix
├── base/                  # shared headless baseline
├── hosts/                 # minimal, laptop
├── modules/
│   ├── cli/               # Home Manager: shell, terminal, XDG
│   ├── desktop/           # platform, theme, Sway, Waybar, Rofi
│   └── system/            # hardware, development, SSH, power, LLM
├── users/will/            # account, Home Manager identity, packages
├── pkgs/                  # custom packages and patches
├── lib/                   # shared Nix helpers
├── scripts/               # validation and benchmarks
└── docs/                  # guides and archive
```

Rules for the layout:

- `hosts/<host>/default.nix` owns the host identity, composition, and policy.
- A NixOS module wires its own Home Manager side under
  `home-manager.users.${config.primaryUser.username}`. Hosts do not import
  feature Home Manager modules.
- `primaryUser.username` is the only source of the username.
- Keep assets next to the module that uses them.
- Desktop integration packages live in `modules/desktop/packages.nix`.
  Host-only tools live in `hosts/laptop/packages.nix`. Personal packages live
  in `users/will/packages.nix`.

See [`modules/README.md`](./modules/README.md) for the full module list.

Git flake commands include tracked working-tree changes. Run `git add` on new
source files before validation. Keep local state and credentials outside the
Git source.

## Release check

Run `./scripts/validate-release.sh` before publishing a release. It is the
single release gate. It runs:

- static checks
- both laptop closures
- both VM tests
- the runtime and Restic smoke suite

It writes `release-validation.json` with one status per check. Any required
check that is blocked fails the gate.

## Who owns what

- **NixOS** — system packages, services, hardware, `/etc`, and the system
  environment.
- **Home Manager** — user packages, shell and XDG config, and user services.
- **Generated** — `~/.config/theme/generated/` is runtime output. Edit the
  templates in `modules/desktop/theme/` instead.
- **External** — settings for Pi, Zed, VS Code, and other apps not referenced
  here are user-owned. This repo does not manage them.

## Daily tools

- **LLM** — `llmfit`, `llm-pull`, `llm-list`, `llm-fit`.
- **Power** — `native-power-profile`, `toggle-battery-reserve`.
- **Desktop** — `waybar-*` and Sway helper scripts.
- **Rofi apps** — `rofi-hub-menu`, `rofi-calendar`, `rofi-clipboard`,
  `rofi-keybinds`, `rofi-network`, `atomic-note` (Waybar task queue), and
  `rofi-screen-time` (`Super+I`). These come from the `rofi-apps` NixOS
  modules.
- **Wallpaper** — use Nautilus **Set as Background**, `wallpaper pick`, or
  `wallpaper set <image>`. `wallpaper set` copies the image to
  `~/.local/state/theme/wallpapers/`, Matugen updates the palette, and swaybg
  applies it. SDDM uses a separate image.

## Docs

[`docs/README.md`](./docs/README.md) is the documentation index.
