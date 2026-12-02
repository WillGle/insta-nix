{ pkgs, ... }:
{
  hardware.enableRedistributableFirmware = true;
  documentation.nixos.enable = false;
  environment.systemPackages = [
    pkgs.git
    pkgs.restic
  ];
}
