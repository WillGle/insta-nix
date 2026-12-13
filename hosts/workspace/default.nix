{ lib, ... }:
{
  imports = [
    ../minimal
    ../../modules/cli
    ../../modules/desktop
  ];

  networking.hostName = lib.mkForce "workspace";
}
