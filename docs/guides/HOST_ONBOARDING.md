# Add a custom host

Most machines do not need this. If you installed `minimal` and want the shared
desktop, switch to `workspace`:

```bash
sudo nixos-rebuild switch --flake path:/etc/nixos#workspace
```

Create a custom host only when the machine needs its own hardware, storage,
power, or policy settings. If NixOS is not installed yet, follow
[`INSTALL.md`](./INSTALL.md).

## What you need

- A host ID, such as `laptop`, `minimal`, or `personal`.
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
| `packages.nix` (optional) | Tools for this machine only. Shared tools live in `modules/personal/packages.nix`. |

The host imports its features directly from `modules/`. Each feature adds
its Home Manager configuration for the primary user where needed.

## 2. Write `hosts/<host-id>/default.nix`

```nix
{ ... }:
{
  imports = [
    ./hardware.nix
    ../../base/default.nix
    ../../modules/users/will/default.nix
    ../../modules/system/ssh
    ../../modules/cli
    ../../modules/desktop
  ];

  primaryUser.username = "<username>";
  networking.hostName = "<host-id>";
  system.stateVersion = "25.11";
}
```

The host owns hardware and policy. Import `modules/personal` if the host
also needs Will's apps and services.

## 3. Add the host to `flake.nix`

```nix
# Inside hostConfigs
<host-id> = mkHost ./hosts/<host-id>;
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

`minimal`, `workspace`, and `personal` use placeholder labels until the installer writes the
real hardware config. Check the root and EFI disks before you boot or install.
Do not use labels to choose or format a disk automatically.
