{
  config,
  lib,
  inputs,
  ...
}:
{
  # Shared full user profile. hosts/laptop uses it with machine-specific
  # hardware and power policy; hosts/will uses it to upgrade a minimal install
  # into the complete desktop. This module composes features and shared policy,
  # not a machine's inventory or storage layout.
  imports = [
    ../../system/maintenance
    ../../system/hardware
    ../../system/llm
    ../../system/secrets
    ../../system/backup
    ../../system/power
    ../../system/gaming.nix
    ../../system/development
    ../../features/shell
    ../../features/desktop
    ../../features/rofi-apps
    ../../features/flatpak
    ../../features/developer-tools
    ./packages.nix
    # The rofi-apps feature is a thin layer over the upstream flake module.
    inputs.rofi-hub.nixosModules.default
  ];

  users.users.${config.primaryUser.username} = {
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

  networking.firewall = {
    # ProtonVPN replies use the physical NIC; strict reverse-path filtering
    # drops them. Force loose mode to preserve asymmetric routing.
    checkReversePath = lib.mkForce "loose";
    trustedInterfaces = [
      "proton0"
    ];
  };
}
