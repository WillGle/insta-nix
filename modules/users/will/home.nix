{ osConfig, ... }:

{
  imports = [
    ./packages.nix
  ];

  home = {
    username = osConfig.primaryUser.username;
    homeDirectory = "/home/${osConfig.primaryUser.username}";
    stateVersion = "25.11";
  };

  programs = {
    home-manager.enable = true;
    bash.shellAliases.zed = "zeditor";
    zsh.shellAliases.zed = "zeditor";
  };
}
