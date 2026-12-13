# Architecture

Insta-Nix is host composition with a light feature layer. A host describes one
machine; a profile composes the features that machine should run; a feature owns
one user-facing capability and splits its NixOS and Home Manager sides.

## Layers

```text
hosts/                 machine identity, hardware, storage, power, host policy
  └── modules/profiles/   composition root for a full machine
        └── modules/features/   reusable capability: NixOS + Home Manager
              ├── modules/desktop, modules/cli, modules/system
              ├── modules/applications
              └── pkgs/       standalone application packages
```

| Layer | Owns | Must not do |
|---|---|---|
| `hosts/<host>` | Hardware, disks, boot, hostname, host-only policy | Reimplement desktop or user configuration |
| `modules/profiles/<profile>` | Feature composition, shared host policy, shared package sets | Own hardware or storage |
| `modules/features/<name>` | One capability, with `default.nix` for NixOS and `home.nix` for Home Manager | Import another feature, a profile, or a host |
| `modules/desktop`, `modules/cli`, `modules/system`, `modules/applications` | Implementation modules used by features | Wire `home-manager.users` directly |
| `pkgs/` | Standalone packages and true overlays | Depend on a host, profile, or feature |
| `install/` | Verified release installation and data tools | Depend on the running system configuration |

## Dependency rules

1. **Hosts own hardware and policy.** A host may import a profile, hardware
   modules, and host-only policy. It does not import feature internals.
2. **Profiles compose features.** A profile may import features, shared system
   modules, and shared package lists. It does not own a machine's hardware.
3. **Features are one-way.** A feature may import implementation modules,
   `modules/lib`, and packages. A feature must not import another feature, a
   profile, or a host.
4. **NixOS and Home Manager stay separate.** `modules/features/<name>/default.nix`
   is a NixOS module. `home.nix` is a Home Manager module. Neither writes
   `home-manager.users`; the flake assembles the per-user module list.
   `modules/system/maintenance` is the remaining pre-split exception.
5. **Application packages are independent.** A package under `pkgs/` may depend
   on nixpkgs, not on a host, profile, or module. Flake outputs expose it as
   `packages.<system>.<name>`.
6. **Overlays are for overrides only.** Keep an overlay when a package must be
   replaced globally, such as the Blueman applet behavior. New applications
   belong in `pkgs/` and `packages`, not in an overlay bundle.
7. **External inputs stay at the boundary.** `rofi-hub` remains a flake input.
   The profile imports its NixOS module; the flake exposes a wrapped feature
   module for external use.

## Features

| Feature | NixOS side | Home Manager side | Used by |
|---|---|---|---|
| `shell` | Login shell and environment translation | `modules/cli` (Fish, Starship, terminal, XDG) | Full profile |
| `desktop` | SDDM, audio, input method, portals, Qt, Sway | Theme, session, Sway, Waybar, Rofi, Blueman dconf | Full profile |
| `rofi-apps` | Upstream `rofi-hub` module, system-profile apps | Upstream `rofi-hub` module, user-profile apps | Full profile (NixOS side) |
| `flatpak` | Typed inventory and system reconciliation | User-scope reconciliation service | Full profile |
| `developer-tools` | Typed manifest and reconciler package | User-scope reconciliation service | Full profile |

The full profile uses the NixOS side of `rofi-apps`, matching the existing
install. The Home Manager side is available for a user-profile install. Do not
enable both at once.

## Flake outputs

```nix
nixosConfigurations.<host>
nixosModules.<feature>
homeManagerModules.<feature>
packages.<system>.<app>
checks.<system>.feature-<name>
```

`mkHost` loads a host module and passes `inputs`, `self`, and `pkgsUnstable`.
Hosts import features directly through their `default.nix` entry points.
Those modules import `linux.nix` for NixOS settings and share Home Manager
setup through `base/home.nix`.

The `shell` and `desktop` feature modules use `primaryUser.username`, which is
declared by `base`. Import `base` (or declare the option) when using those
modules outside this repository.

## Checks

- `feature-<name>` evaluates the module with the feature present and absent.
- `feature-rofi-apps` also checks that the package option accepts an override.
- Existing host, Flatpak inventory, developer-tools, backup, secrets, and shell
  checks remain unchanged.
- `make check` is the local gate. `make build-all` proves the host closures.

## Adding a feature

1. Create `modules/features/<name>/default.nix` for NixOS configuration.
2. Create `modules/features/<name>/home.nix` for Home Manager configuration.
3. Import implementation modules; do not import another feature.
4. Add the feature to the host or its parent module.
5. Add its Home Manager module to the relevant entry point's `home-manager.users.<name>.imports` list.
6. Expose `nixosModules.<name>` and `homeManagerModules.<name>`.
7. Add a `feature-<name>` check under `tests/features.nix`.
8. Document the ownership in `modules/README.md`.
