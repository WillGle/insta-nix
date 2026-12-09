{ lib, ... }:
{
  # Stage 2 of the standard install. hosts/minimal owns the installed base and
  # the generated hardware config; this host adds the full will profile on the
  # same disk. Switching to it does not repartition or reinstall.
  imports = [
    ../minimal/default.nix
    ../../modules/profiles/will
    ../../modules/system/hardware/graphics.nix
    ../../modules/system/insta-nix-cli.nix
  ];

  networking.hostName = lib.mkForce "will";
}
