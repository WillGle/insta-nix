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
  scripts = import ../../../lib/mk-home-script.nix {
    inherit pkgs lib;
    defaultDir = ./.;
  };
  inherit (scripts) mkScript scriptFile;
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
  monitor = mkScript {
    name = "sway-monitor-setup";
    runtimeInputs = with pkgs; [
      jq
      libnotify
      rofi
      sway
    ];
  };
  screenshot = mkScript {
    name = "screenshot";
    runtimeInputs = with pkgs; [
      coreutils
      grim
      libnotify
      slurp
      wl-clipboard
    ];
  };
  screenRec = mkScript {
    name = "screen-rec";
    runtimeInputs = with pkgs; [
      coreutils
      gnugrep
      jq
      libnotify
      procps
      slurp
      util-linux
      wf-recorder
      wireplumber
    ];
    vars = {
      signalCritical = osConfig.theme.signal.critical;
      themeAccent = osConfig.theme.colors.accent;
      renderDevice = lib.escapeShellArg osConfig.instaNix.sway.recorderDevice;
    };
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
        ${osConfig.instaNix.sway.outputConfig}
        seat * xcursor_theme ${osConfig.theme.cursor.name} ${toString osConfig.theme.cursor.size}
      '';
  };

  home.file = {
    ".local/bin/screenshot" = scriptFile screenshot;
    ".local/bin/screen-rec" = scriptFile screenRec;
    ".local/bin/monitor-setup" = scriptFile monitor;
  };

  systemd.user.services.swayidle = {
    Unit = {
      Description = "Sway lock and logind idle state";
      After = [ "sway-session.target" ];
      PartOf = [ "sway-session.target" ];
    };
    Service = {
      ExecStart = ''
        ${pkgs.swayidle}/bin/swayidle -w idlehint 300 lock "${config.home.homeDirectory}/.local/bin/theme-lock" before-sleep "${config.home.homeDirectory}/.local/bin/theme-lock"
      '';
      Restart = "on-failure";
    };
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
