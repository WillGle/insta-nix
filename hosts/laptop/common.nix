{ config, lib, ... }:
{
  imports = [
    ./hardware.nix
    ../../modules/system/inventory.nix
    ../../modules/system/insta-nix-cli.nix
    ../../modules/system/deployment-watchdog.nix
    ../../modules/system/first-boot.nix
    ./storage.nix
    ../../base/default.nix
    ../../modules/system/ssh
    ../../modules/users/will/default.nix
  ];

  instaNix.inventory = import ./inventory.nix { inherit lib; };

  primaryUser.username = "will";
  networking.hostName = "laptop";
  users.users.${config.primaryUser.username} = {
    extraGroups = [
      "wheel"
      "networkmanager"
    ];
    openssh.authorizedKeys.keys = import ./ssh-keys.nix;
  };

  boot.loader = {
    systemd-boot.enable = true;
    efi.canTouchEfiVariables = true;
  };

  system.stateVersion = "25.11";
}
