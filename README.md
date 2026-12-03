# Insta-Nix

Personal NixOS configuration for an AMD laptop and a minimal UEFI
install target.

## Hosts

- `laptop` — Sway desktop, Home Manager, local LLM tools, Waybar,
  Rofi.
- `laptop-base` — minimal recovery profile for installing the laptop over SSH.
- `minimal` — console-only NixOS for fresh installs and older hardware.

```bash
nix flake show --no-write-lock-file git+file:///etc/nixos
```

## Install

Boot the NixOS Minimal ISO and install a prebuilt, verified release from the
controller. See the [remote install guide](./docs/guides/INSTALL.md) for the
builder, disk preflight and post-reboot checks.

## Check, build, switch

```bash
make check
make build
```

Raw equivalent:

```bash
./scripts/validate.sh
nix build --no-link --no-write-lock-file \
  git+file:///etc/nixos#nixosConfigurations.laptop.config.system.build.toplevel
```

`make` targets: `check`, `build`, `switch`, `diff`, `update`, `clean`.
`scripts/validate.sh` runs `git diff --check`, `git diff --cached --check`,
and `nix flake check` (formatting, statix, deadnix, shellcheck).

Read-only health and inventory report:

```bash
./scripts/doctor.sh
./scripts/doctor.sh --json
```

See [`docs/automation/DOCTOR.md`](./docs/automation/DOCTOR.md) for profiles,
checks, exit codes, and redaction.

Enable the pre-commit hook:

```bash
git config core.hooksPath .githooks
```

Apply only after check and build pass:

```bash
sudo nixos-rebuild switch --flake git+file:///etc/nixos#laptop
```

After switching, verify the affected services. A successful build does not
prove the new generation is active.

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

- `hosts/<host>/default.nix` owns identity, composition, and host-only policy.
- NixOS modules wire their own Home Manager side under
  `home-manager.users.${config.primaryUser.username}`. Hosts do not import
  feature Home Manager modules.
- `primaryUser.username` is the single username source.
- Assets live next to the module that consumes them.
- `modules/desktop/packages.nix` owns desktop integration packages,
  `hosts/laptop/packages.nix` owns host-only tools, and
  `users/will/packages.nix` owns personal user packages.

See [`modules/README.md`](./modules/README.md) for the full module table.

Git flake commands include tracked working-tree changes. `git add` new source
files before validation. Keep local state and credentials outside the Git
source.

Run `./scripts/validate-release.sh` before publishing a release. It is the
single gate for static checks, both laptop closures, both VM tests, and the
runtime/Restic smoke suite, and it writes `release-validation.json` with
per-check statuses. Required blocked checks fail the gate.

## Ownership

- **NixOS** — system packages, services, hardware, `/etc`, system environment.
- **Home Manager** — user packages, shell/XDG config, user services.
- **Generated** — `~/.config/theme/generated/` is runtime output; edit the
  templates or `modules/desktop/theme/` instead.
- **External** — Pi, Zed, VS Code, and other unreferenced app settings are
  user-owned; they are not managed here.

## Daily tools

- **LLM** — `llmfit`, `llm-pull`, `llm-list`, `llm-fit`.
- **Power** — `native-power-profile`, `toggle-battery-reserve`.
- **Desktop** — `waybar-*`, Sway helper scripts.
- **Rofi apps** — `rofi-hub-menu`, `rofi-calendar`, `rofi-clipboard`,
  `rofi-keybinds`, `rofi-network`, `atomic-note` (Waybar task queue), and
  `rofi-screen-time` (`Super+I`); provided by the `rofi-apps` NixOS modules.
- **Wallpaper** — Nautilus **Set as Background**, `wallpaper pick`, or
  `wallpaper set <image>`. `wallpaper set` copies the image to
  `~/.local/state/theme/wallpapers/`, Matugen updates the palette, and
  swaybg applies it. SDDM keeps a separate image.

## Docs

- [`docs/README.md`](./docs/README.md) — documentation index.
