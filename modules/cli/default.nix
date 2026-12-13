{ config, pkgs, ... }:
{
  imports = [
    ../../base/home.nix
    ./linux.nix
  ];

  home-manager.users.${config.primaryUser.username}.imports = [ ./home.nix ];

  environment.systemPackages = with pkgs; [
    eza
    fastfetch
    fd
    git
    ripgrep
  ];
}
