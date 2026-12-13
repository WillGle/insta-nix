{ lib, ... }:
{
  imports = [ ./linux.nix ];

  options.primaryUser.username = lib.mkOption {
    type = lib.types.str;
    description = "Primary interactive user for this host.";
  };
}
