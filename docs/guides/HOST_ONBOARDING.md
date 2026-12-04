# Add a host

This guide adds a new machine to the flake. If the machine does not run NixOS
yet, install it with [`INSTALL.md`](./INSTALL.md) first.

## What you need

- A host ID, such as `laptop` or `minimal`.
- A username for `primaryUser.username`.
- A hardware config from `nixos-generate-config`.

## 1. Create the host folder

```bash
mkdir -p hosts/<host-id>
```

Add these files:

| File | Purpose |
|---|---|
| `hardware.nix` | Filesystems, drivers, and `initrd` settings from `nixos-generate-config`. The installer creates it. Edit it only when you add hardware. |
| `default.nix` | Host identity and policy: `primaryUser.username`, `networking.hostName`, firewall, extra `fileSystems`, `swapDevices`, user groups, shell, boot loader, Nix tuning, and udev quirks. |
| `packages.nix` (optional) | Tools used only on this machine. Import it from `default.nix`. |

Do not create a host `home.nix`. The NixOS module wires Home Manager under
`home-manager.users.${config.primaryUser.username}`. Keep assets next to the
module that owns them, not in the host folder.

## 2. Write `hosts/<host-id>/default.nix`

```nix
{ ... }:
{
  imports = [
    ./hardware.nix
    ../../base/default.nix
    ../../users/will/default.nix
    ../../modules/system/ssh
    # ../../modules/system/development
    # ../../modules/system/hardware
    # ../../modules/desktop/default.nix
    # ../../modules/system/power
    # ../../modules/system/gaming.nix
  ];

  primaryUser.username = "<username>";
  networking.hostName = "<host-id>";
  system.stateVersion = "25.11";
}
```

The host chooses the desktop and hardware modules it needs. Do not copy the
laptop's LLM or native-power modules to another machine without checking their
dependencies first.

## 3. Add the host to `flake.nix`

```nix
nixosConfigurations.<host-id> = mkHost {
  hostModule = ./hosts/<host-id>/default.nix;
  # Omit this if the machine does not need Home Manager.
  homeModule = ./users/will/home.nix;
};
```

## 4. Validate

Run `git add` on new source files first. The flake Git source does not see
untracked files.

```bash
./scripts/validate.sh
nix build --no-link --no-write-lock-file \
  git+file:///etc/nixos#nixosConfigurations.<host-id>.config.system.build.toplevel
```

Avoid `path:/etc/nixos`. It can copy ignored files into the Nix store.

The generic `minimal` profile uses filesystem labels as placeholders. Treat
these mounts as manual-only: independently identify the root and EFI devices
and review the configuration before boot or installation. The labels are not
an approved provisioning contract and must not be used to select or format a
disk automatically.
