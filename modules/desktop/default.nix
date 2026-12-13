{ config, inputs, ... }:
{
  imports = [
    ../../base/home.nix
    ./linux.nix
    ../features/rofi-apps
    inputs.rofi-hub.nixosModules.default
  ];

  hardware.graphics.enable = true;

  home-manager.users.${config.primaryUser.username}.imports = [
    ../features/desktop/home.nix
  ];
}
