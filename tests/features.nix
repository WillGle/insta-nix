{
  lib,
  pkgs,
  inputs,
}:
let
  system = pkgs.stdenv.hostPlatform.system;

  # Evaluate only the modules under test. Accessing a few config values is
  # enough to catch option, assertion, and import errors without building a
  # full system closure.
  mk =
    modules:
    lib.nixosSystem {
      inherit system;
      modules = [
        {
          options.primaryUser.username = lib.mkOption {
            type = lib.types.str;
            default = "will";
          };
          config = {
            nixpkgs.hostPlatform = system;
            system.stateVersion = "25.11";
          };
        }
      ]
      ++ modules;
    };

  bool = value: lib.boolToString value;
  check =
    name: lines:
    pkgs.runCommand "check-feature-${name}" { } ''
      set -eu
      ${lines}
      touch $out
    '';

  shellOn = mk [ ../modules/features/shell/default.nix ];
  shellOff = mk [ ];

  desktopOn = mk [ ../modules/features/desktop/default.nix ];
  desktopOff = mk [ ];

  rofiModules = [
    inputs.rofi-hub.nixosModules.default
    ../modules/features/rofi-apps/default.nix
  ];
  rofiOn = mk rofiModules;
  rofiOff = mk [ ];
  rofiOverride = mk (
    rofiModules
    ++ [
      { services.rofi-apps.atomic-note.package = pkgs.hello; }
    ]
  );

  flatpakOn = mk [ ../modules/features/flatpak/default.nix ];
  flatpakOff = mk [ ];

  developerToolsOn = mk [ ../modules/features/developer-tools/default.nix ];
  developerToolsOff = mk [ ];
in
{
  feature-shell = check "shell" ''
    test ${bool shellOn.config.programs.fish.enable} = true
    test ${bool (shellOn.config.users.users.will.shell == pkgs.fish)} = true
    test ${bool shellOff.config.programs.fish.enable} = false
  '';

  feature-desktop = check "desktop" ''
    test ${bool desktopOn.config.services.displayManager.sddm.enable} = true
    test ${bool desktopOn.config.programs.sway.enable} = true
    test ${bool desktopOn.config.services.flatpak.enable} = true
    test ${bool desktopOff.config.services.displayManager.sddm.enable} = false
    test ${bool desktopOff.config.programs.sway.enable} = false
  '';

  feature-rofi-apps = check "rofi-apps" ''
    test ${bool rofiOn.config.services.rofi-apps.atomic-note.enable} = true
    test ${bool rofiOn.config.services.rofi-apps.menu.enable} = true
    test ${bool (rofiOff.config.services ? rofi-apps)} = false
    test ${bool (builtins.elem pkgs.hello rofiOverride.config.environment.systemPackages)} = true
  '';

  feature-flatpak = check "flatpak" ''
    test ${bool flatpakOn.config.instaNix.flatpak.reconcile.enable} = true
    test ${bool (flatpakOn.config.systemd.services ? flatpak-reconcile-system)} = true
    test ${
      bool (
        builtins.length (builtins.filter (app: app.enable) flatpakOn.config.instaNix.flatpak.apps) == 12
      )
    } = true
    test ${bool (flatpakOff.config ? instaNix)} = false
  '';

  feature-developer-tools = check "developer-tools" ''
    test ${bool developerToolsOn.config.instaNix.developerTools.enable} = true
    test ${
      bool (developerToolsOn.config.environment.etc ? "insta-nix/developer-tools/manifest.json")
    } = true
    test ${bool (developerToolsOff.config ? instaNix)} = false
  '';
}
