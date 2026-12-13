{
  config,
  lib,
  pkgs,
  ...
}:
{
  users.users.${config.primaryUser.username}.shell = pkgs.zsh;
  programs.zsh.enable = true;

  # Home Manager owns ll; remove the competing NixOS default.
  environment.shellAliases.ll = lib.mkForce null;
}
