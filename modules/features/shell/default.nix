{
  config,
  lib,
  pkgs,
  ...
}:
{
  # NixOS side of the shell feature: login shell and environment translation.
  # The interactive configuration (Fish, Starship, terminal) is Home Manager.
  users.users.${config.primaryUser.username}.shell = pkgs.fish;

  programs.fish = {
    enable = true;
    # Translate the NixOS environment once at build time instead of spawning
    # bash/fenv on every interactive shell start.
    useBabelfish = true;
  };

  # Home Manager owns ll; remove the competing NixOS default.
  environment.shellAliases.ll = lib.mkForce null;
}
