{ lib, ... }:
{
  imports = [
    ../minimal
    ../../modules/cli
    ../../modules/desktop
    ../../modules/personal
    ../../modules/system/hardware/graphics.nix
    ../../modules/system/insta-nix-cli.nix
  ];

  networking.hostName = lib.mkForce "personal";
}
