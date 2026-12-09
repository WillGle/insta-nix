{ pkgs, ... }:
{
  imports = [
    ./common.nix
    ../../modules/system/backup
  ];

  hardware.enableRedistributableFirmware = true;
  documentation.nixos.enable = false;
  environment.systemPackages = [
    pkgs.git
    pkgs.jq
    pkgs.restic
  ];
}
