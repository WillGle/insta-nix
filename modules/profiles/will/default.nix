{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
{
  # Shared full user profile. hosts/laptop uses it with machine-specific
  # hardware and power policy; hosts/will uses it to upgrade a minimal install
  # into the complete desktop. This module owns the desktop and user-facing
  # system stack, not a machine's inventory or storage layout.
  imports = [
    ../../system/maintenance
    ../../system/hardware
    ../../system/llm
    ../../system/secrets
    ../../system/backup
    ../../system/power
    ../../system/gaming.nix
    ../../desktop/default.nix
    ../../system/development
    ../../applications/flatpak-reconcile.nix
    ../../applications/developer-tools.nix
    ./apps.nix
    ./packages.nix
    inputs.rofi-hub.nixosModules.default
  ];

  users.users.${config.primaryUser.username} = {
    shell = pkgs.fish;
    extraGroups = [
      "video"
      "input"
      "seat"
      "audio"
      "dialout"
      "bluetooth"
      "docker"
      "render"
      "wireshark"
    ];
  };

  programs.fish = {
    enable = true;
    # Translate the NixOS environment once at build time instead of spawning
    # bash/fenv on every interactive shell start.
    useBabelfish = true;
  };

  # Home Manager owns ll; remove the competing NixOS default.
  environment.shellAliases.ll = lib.mkForce null;

  networking.firewall = {
    # ProtonVPN replies use the physical NIC; strict reverse-path filtering
    # drops them. Force loose mode to preserve asymmetric routing.
    checkReversePath = lib.mkForce "loose";
    trustedInterfaces = [
      "proton0"
    ];
  };

  services.rofi-apps = {
    atomic-note.enable = true;
    calendar.enable = true;
    clipboard.enable = true;
    keybinds.enable = true;
    network.enable = true;
    screen-time.enable = true;
    menu.enable = true;
  };
}
