# Module inventory

This page lists who owns what. Each `default.nix` is a module entrypoint.

A NixOS module that owns a Home Manager side wires it itself:

```nix
home-manager.users.${config.primaryUser.username}.imports = [ ./home.nix ];
```

Hosts do not import feature Home Manager modules.

## Hosts and user

| Module | Type | Owns | Used by |
|---|---|---|---|
| `hosts/minimal` | NixOS | UEFI install base and console/SSH policy | `flake.nix`, `hosts/will` |
| `hosts/will` | NixOS | Stage-2 full profile on a minimal install | `flake.nix` |
| `hosts/test` | NixOS module | Disposable CI host for the VM boot test | `tests/test-host-vm.nix` |
| `hosts/laptop` | NixOS | Laptop identity, hardware, and host policy | `flake.nix` |
| `hosts/laptop/base.nix` | NixOS | Recovery/base system with backup restore tools | `flake.nix` |
| `hosts/recovery-iso` | NixOS | Custom UEFI recovery ISO | `flake.nix`, `tests/recovery-iso-test.sh` |
| `hosts/laptop/backup.nix` | NixOS | Proposed Restic source list, disabled | `hosts/laptop/default.nix` |
| `modules/profiles/will` | NixOS | Shared full desktop and user stack | `hosts/laptop`, `hosts/will` |
| `modules/profiles/will/apps.nix` | NixOS | Full-profile Flatpak app list | `modules/profiles/will` |
| `modules/profiles/will/packages.nix` | NixOS | Shared diagnostics, network, and media tools | `modules/profiles/will` |
| `base` | NixOS | Shared headless baseline and the `primaryUser.username` option | Laptop, laptop-base, minimal, test |
| `modules/users/will/default.nix` | NixOS | Account and primary-user identity | Laptop, laptop-base, minimal, test; `will` via minimal |
| `modules/users/will/home.nix` | Home Manager | User identity, personal packages, and the CLI aggregator | `flake.nix` `homeModule` for laptop and will |
| `modules/users/will/packages.nix` | Home Manager | Personal application selection | `modules/users/will/home.nix` |

## CLI

| Module | Type | Owns | Used by |
|---|---|---|---|
| `modules/cli` | Home Manager | Shell, terminal, and XDG aggregation | `modules/users/will/home.nix` |
| `modules/cli/shell` | Home Manager | Fish, Starship, FZF, Zoxide, Direnv, aliases, and opt-in Fastfetch | `modules/cli` |
| `modules/cli/terminal.nix` | Home Manager | Foot, Tmux, and Yazi | `modules/cli` |
| `modules/cli/xdg.nix` | Home Manager | XDG folders and terminal dconf | `modules/cli` |

## Desktop

| Module | Type | Owns | Used by |
|---|---|---|---|
| `modules/desktop/default.nix` | NixOS | SDDM, audio, input method, portal, Qt, nix-ld, MIME defaults, desktop platform, and the HM `home.nix` wiring | Hosts with a desktop |
| `modules/desktop/mime.nix` | NixOS | System MIME defaults in `/etc/xdg/mimeapps.list` | Desktop default |
| `modules/desktop/home.nix` | Home Manager | Theme, session, input method, Sway, Waybar, and Rofi | Desktop default |
| `modules/desktop/packages.nix` | NixOS | Desktop integration packages, fonts, cursors, and the Rofi override | Desktop default |
| `modules/desktop/bluetooth.nix` | NixOS + HM dconf | Blueman service, D-Bus and systemd packages, and the dconf plugin list | Desktop default |
| `modules/desktop/session.nix` | Home Manager | Wallpaper portal, Dunst, Udiskie, Blueman, Cliphist, and Polkit user services | Desktop home |
| `modules/desktop/theme/default.nix` | NixOS | Theme option schema and assertions | Desktop default |
| `modules/desktop/theme/defaults.nix` | Nix | Default color, font, cursor, and wallpaper values | Theme default |
| `modules/desktop/theme/home.nix` | Home Manager | Template deployment, generated links, theme-apply, and wallpaper scripts | Desktop home |
| `modules/desktop/sway/default.nix` | Home Manager | Sway config and assets, helper scripts, wallpaper and lock services, and the session target | Desktop home |
| `modules/desktop/input-method.nix` | Home Manager | Fcitx5 session-start boundary | Desktop home |
| `modules/desktop/waybar/default.nix` | Home Manager | Waybar config, bar helpers, and user unit lifecycle | Desktop home |
| `modules/desktop/rofi/default.nix` | Home Manager | Rofi base theme, config, and general modes | Desktop home |
| `modules/desktop/lib/network.sh` | Shell library | NetworkManager query helpers | Waybar network info |

## Applications

| Module | Type | Owns | Used by |
|---|---|---|---|
| `modules/applications/flatpak.nix` | NixOS | Typed Flatpak inventory schema, validation, and generated manifest | Reconcile module |
| `modules/applications/flatpak-reconcile.nix` | NixOS + HM import | Reconciler package, system oneshot service and timer, and user service import | `modules/profiles/will` |
| `modules/applications/flatpak-reconcile-home.nix` | Home Manager | User-scope `flatpak-reconcile` oneshot service and timer | Reconcile module |
| `modules/applications/assets/flatpak-reconcile.sh` | Shell asset | Plan/apply/status reconciliation, remote identity, bounded retry, lock, and status | Reconcile module |
| `modules/applications/developer-tools.nix` | NixOS + HM import | Typed external uv/npm tool schema, validation, generated manifest, and reconciler package | `modules/profiles/will` |
| `modules/applications/developer-tools-home.nix` | Home Manager | User-scope `developer-tools-reconcile` oneshot service and timer | Developer-tools module |
| `modules/applications/assets/developer-tools-reconcile.sh` | Shell asset | Plan/apply/status reconciliation, exact versions, scoped runtime, bounded retry, lock, and status | Developer-tools module |

## System

| Module | Type | Owns | Used by |
|---|---|---|---|
| `modules/system/hardware/default.nix` | NixOS | Firmware, Bluetooth, OpenLogi, and usbmuxd | `modules/profiles/will` |
| `modules/system/hardware/bluetooth.nix` | NixOS | Bluetooth ghost-prune service | Hardware module |
| `modules/system/hardware/openlogi.nix` | NixOS | OpenLogi option, daemon, and udev rules | Hardware module |
| `modules/system/hardware/graphics.nix` | NixOS | Hardware-generic Mesa, VA-API, and Vulkan stack | `hosts/will`, `graphics-amd.nix` |
| `modules/system/hardware/graphics-amd.nix` | NixOS | AMD graphics, firmware, and OpenCL packages | `hosts/laptop` |
| `modules/system/development/default.nix` | NixOS | Wireshark, Nix audit tools, and IaC/Kubernetes/Docker aggregation | `modules/profiles/will` |
| `modules/system/development/docker.nix` | NixOS | Docker daemon and storage driver | Development module |
| `modules/system/ssh/default.nix` | NixOS | OpenSSH policy and the `primaryUser` allow-list | Hosts |
| `modules/system/maintenance/default.nix` | NixOS + HM home | Journal maintenance, fstrim, and `home-cleanup` wiring | `modules/profiles/will` |
| `modules/system/maintenance/home.nix` | Home Manager | `home-cleanup` script, unit, timer, and desktop-entry quarantine | Maintenance NixOS module |
| `modules/system/maintenance/assets/home-cleanup.sh` | Shell asset | Cache, log, and history pruning plus broken desktop-entry quarantine | Maintenance HM module |
| `modules/system/power/default.nix` | NixOS | Power profile and native power policy aggregation | `modules/profiles/will` |
| `modules/system/power/native-power.nix` | NixOS | Native profile scripts, sudo rules, services, and assets | Power module |
| `modules/system/llm/default.nix` | NixOS | Typed model inventory and manifest, pinned `llm-pull`, local LLM packages, wrappers, and assets | `modules/profiles/will` |
| `modules/system/secrets/options.nix` | NixOS | Typed runtime credential metadata, manifest, and mode/path/password-hash assertions | Secrets module |
| `modules/system/secrets/default.nix` | NixOS | `secret-check` and guard tools, `/etc` manifest, and password-hash wiring | `modules/profiles/will` |
| `modules/system/secrets/sops.nix` | NixOS | Pinned sops-nix and age mapping, plus the boot-safe guard unit | Secrets module |
| `modules/system/secrets/assets/secret-check.sh` | Shell asset | Consumer credential presence and metadata check plus status | Secrets module |
| `modules/system/secrets/assets/sops-install-guard.sh` | Shell asset | Boot-safe sops provisioning and metadata-only status | Secrets module |
| `modules/system/backup/options.nix` | NixOS | Typed backup policy and source allowlist, C01/remote/local assertions, and non-secret manifest | Backup module |
| `modules/system/backup/default.nix` | NixOS | Packaged `insta-nix-data`, disabled-by-default scheduled oneshot, bounded timer/retry/low I/O, and restore tools | `modules/profiles/will`, `hosts/laptop/base.nix` |
| `modules/system/backup/assets/app-snapshot.sh` | Shell asset | C03 safe staged app and SQLite snapshots, required/optional hooks, no source changes, and interruption cleanup | Backup module `insta-nix-app-snapshot` |
| `modules/system/gaming.nix` | NixOS | Steam, gamemode, and gaming policy | `modules/profiles/will` |

## Shared helpers

| Helper | Owns | Used by |
|---|---|---|
| `modules/lib/mk-script.nix` | `writeShellApplication` wrapper for shebang assets with placeholder rendering | System and desktop modules |
| `modules/lib/mk-home-script.nix` | Home Manager `mkScript` and `scriptFile` pair | Sway, Rofi, Waybar |
