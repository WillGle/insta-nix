# Add a custom host

Most machines do not need this. If you installed `minimal` and want the full
desktop, switch to `will`:

```bash
sudo nixos-rebuild switch --flake path:/etc/nixos#will
```

Create a custom host only when the machine needs its own hardware, storage,
power, or policy settings. If NixOS is not installed yet, follow
[`INSTALL.md`](./INSTALL.md).

## What you need

- A host ID, such as `laptop`, `minimal`, or `will`.
- A username for `primaryUser.username`.
- A hardware config from `nixos-generate-config`.

## 1. Create the folder

```bash
mkdir -p hosts/<host-id>
```

Add these files:

| File | Purpose |
|---|---|
| `hardware.nix` | Disk mounts, drivers, and `initrd` settings. The installer creates it. Edit it only when hardware changes. |
| `default.nix` | Host name, user, firewall, mounts, swap, groups, boot loader, Nix settings, and udev rules. |
| `packages.nix` (optional) | Tools for this machine only. Shared tools live in `modules/profiles/will/packages.nix`. |

Do not create a `home.nix` in the host folder. Home Manager configuration lives
in `modules/features/<name>/home.nix` and `modules/users/`. The flake assembles
those modules into the host's `homeModules` list. Keep assets next to the module
that uses them.

## 2. Write `hosts/<host-id>/default.nix`

```nix
{ ... }:
{
  imports = [
    ./hardware.nix
    ../../base/default.nix
    ../../modules/users/will/default.nix
    ../../modules/system/ssh
    # Full desktop and shared user stack:
    # ../../modules/profiles/will
  ];

  primaryUser.username = "<username>";
  networking.hostName = "<host-id>";
  system.stateVersion = "25.11";
}
```

The host owns hardware and policy. `modules/profiles/will` is the shared full
desktop. Do not copy the laptop's AMD power or LLM settings to another machine
without checking them first.

## 3. Add the host to `flake.nix`

```nix
nixosConfigurations.<host-id> = mkHost {
  hostModule = ./hosts/<host-id>/default.nix;
  # Omit this if the machine does not need Home Manager.
  homeModules = [
    ./modules/users/will/home.nix
    ./modules/features/shell/home.nix
    ./modules/features/desktop/home.nix
    ./modules/features/flatpak/home.nix
    ./modules/features/developer-tools/home.nix
  ];
};
```

## 4. Validate

Run `git add` on new files first. The flake Git source does not see untracked
files.

```bash
./scripts/validate.sh
nix build --no-link --no-write-lock-file \
  git+file:///etc/nixos#nixosConfigurations.<host-id>.config.system.build.toplevel
```

Do not use `path:/etc/nixos` here. It can copy ignored files into the Nix
store.

## Disk labels

`minimal` and `will` use placeholder labels until the installer writes the
real hardware config. Check the root and EFI disks before you boot or install.
Do not use labels to choose or format a disk automatically.
