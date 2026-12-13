{
  config,
  inputs,
  pkgsUnstable,
  self,
  ...
}:
{
  imports = [ inputs.home-manager.nixosModules.home-manager ];

  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = true;
    backupFileExtension = "backup";
    extraSpecialArgs = { inherit inputs self pkgsUnstable; };

    users.${config.primaryUser.username} = {
      home = {
        username = config.primaryUser.username;
        homeDirectory = config.users.users.${config.primaryUser.username}.home;
        stateVersion = "25.11";
      };

      programs.home-manager.enable = true;
    };
  };
}
