{ config, ... }:
{
  imports = [
    ../../base/home.nix
    ./linux.nix
  ];

  home-manager.users.${config.primaryUser.username}.imports = [
    ../users/will/home.nix
    ../features/flatpak/home.nix
    ../features/developer-tools/home.nix
  ];
}
