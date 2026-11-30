{
  config,
  lib,
  osConfig,
  pkgs,
  ...
}:
let
  touchpadStateConf = "${config.xdg.stateHome}/sway/touchpad.conf";
  themeWallpaperPath = lib.optionalString (osConfig.theme.wallpaper.source != null) (
    toString osConfig.theme.wallpaper.source
  );
  mkScript = import ../../../lib/mk-script.nix {
    inherit pkgs lib;
    defaultDir = ./.;
  };
  wallpaper = mkScript {
    name = "sway-wallpaper";
    runtimeInputs = with pkgs; [
      coreutils
      swaybg
    ];
    vars = {
      swaybg = lib.getExe pkgs.swaybg;
      fallback = themeWallpaperPath;
    };
  };
  touchpad = mkScript {
    name = "sway-touchpad";
    vars = { inherit touchpadStateConf; };
    runtimeInputs = with pkgs; [
      coreutils
      jq
      libnotify
      sway
      util-linux
    ];
  };
  rotate = mkScript {
    name = "sway-rotate";
    runtimeInputs = with pkgs; [
      jq
      libnotify
      sway
    ];
  };
in
lib.mkIf osConfig.programs.sway.enable {
  wayland.windowManager.sway = {
    enable = true;
    package = null;
    config = null;
    systemd = {
      dbusImplementation = osConfig.services.dbus.implementation;
      variables = [
        "DISPLAY"
        "WAYLAND_DISPLAY"
        "SWAYSOCK"
        "XDG_CURRENT_DESKTOP"
        "XDG_SESSION_DESKTOP"
        "XDG_SESSION_TYPE"
        "NIXOS_OZONE_WL"
      ];
    };
    extraConfig =
      builtins.replaceStrings
        [ "@touchpadStateConf@" "@touchpad@" "@rotate@" ]
        [ touchpadStateConf (lib.getExe touchpad) (lib.getExe rotate) ]
        (builtins.readFile ./config)
      + ''
        seat * xcursor_theme ${osConfig.theme.cursor.name} ${toString osConfig.theme.cursor.size}
      '';
  };

  systemd.user.services.swayidle = {
    Unit = {
      Description = "Sway lock and logind idle state";
      After = [ "sway-session.target" ];
      PartOf = [ "sway-session.target" ];
    };
    Service.ExecStart = ''
      ${pkgs.swayidle}/bin/swayidle -w idlehint 300 lock "${pkgs.swaylock}/bin/swaylock -f" before-sleep "${pkgs.swaylock}/bin/swaylock -f"
    '';
    Install.WantedBy = [ "sway-session.target" ];
  };

  systemd.user.services.swaybg = {
    Unit = {
      Description = "Sway wallpaper daemon";
      After = [ "sway-session.target" ];
      PartOf = [ "sway-session.target" ];
      ConditionEnvironment = "WAYLAND_DISPLAY";
    };
    Service = {
      ExecStart = lib.getExe wallpaper;
      Restart = "on-failure";
      RestartSec = "2s";
    };
    Install.WantedBy = [ "sway-session.target" ];
  };
}
