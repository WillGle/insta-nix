{
  config,
  lib,
  ...
}:
{
  imports = [
    ../system/maintenance
    ../system/hardware
    ../system/llm
    ../system/secrets
    ../system/backup
    ../system/power
    ../system/gaming.nix
    ../system/development
    ../features/flatpak
    ../features/developer-tools
    ./packages.nix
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

  services.flatpak.enable = true;

  networking.firewall = {
    # ProtonVPN replies use the physical NIC; strict reverse-path filtering
    # drops them. Force loose mode to preserve asymmetric routing.
    checkReversePath = lib.mkForce "loose";
    trustedInterfaces = [
      "proton0"
    ];
  };
}
