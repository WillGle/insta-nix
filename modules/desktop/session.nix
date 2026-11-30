{
  config,
  lib,
  osConfig,
  pkgs,
  ...
}:
let
  themeApplyPath = "${config.xdg.configHome}/theme/theme-apply";
in
{
  systemd.user.services = {
    wallpaper-portal = lib.mkIf osConfig.theme.runtime.enable {
      Unit = {
        Description = "Apply GTK Wallpaper portal selections through Matugen";
        After = [ "graphical-session.target" ];
        PartOf = [ "graphical-session.target" ];
        ConditionPathExists = "${config.xdg.configHome}/background";
      };
      Service = {
        Type = "oneshot";
        ExecStart = "${pkgs.bash}/bin/bash ${config.xdg.configHome}/theme/wallpaper-portal ${config.xdg.configHome}/background";
        TimeoutStartSec = "180s";
      };
    };

    theme-apply = lib.mkIf osConfig.theme.runtime.enable {
      Unit = {
        Description = "Generate runtime theme palette for core Wayland surfaces";
      };
      Service = {
        Type = "oneshot";
        # Use an absolute interpreter: the unit starts with an empty PATH.
        ExecStart = "${pkgs.bash}/bin/bash ${themeApplyPath}";
        TimeoutStartSec = "120s";
      };
      Install = {
        WantedBy = [ "default.target" ];
      };
    };

    polkit-agent = {
      Unit = {
        Description = "Polkit Authentication Agent";
        After = [ "graphical-session.target" ];
        PartOf = [ "graphical-session.target" ];
        StartLimitBurst = 3;
        StartLimitIntervalSec = "30s";
      };
      Service = {
        ExecStart = "${pkgs.lxqt.lxqt-policykit}/bin/lxqt-policykit-agent";
        Restart = "on-failure";
        RestartSec = "3s";
        RestartPreventExitStatus = [ "SIGABRT" ];
      };
      Install = {
        WantedBy = [ "graphical-session.target" ];
      };
    };

    hyprpaper = {
      Unit = {
        Description = "Hyprland wallpaper daemon";
        After = [ "hyprland-session.target" ];
        PartOf = [ "hyprland-session.target" ];
      };
      Service = {
        ExecStart = "${pkgs.hyprpaper}/bin/hyprpaper";
        Restart = "on-failure";
        RestartSec = "2s";
      };
      Install.WantedBy = [ "hyprland-session.target" ];
    };

    dunst = {
      Unit = {
        Description = "Dunst notification daemon";
        After = [ "graphical-session.target" ];
        PartOf = [ "graphical-session.target" ];
      };
      Service = {
        ExecStart = "${pkgs.dunst}/bin/dunst";
        Restart = "on-failure";
        RestartSec = "2s";
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };

    udiskie = {
      Unit = {
        Description = "Udiskie removable-device tray";
        After = [ "graphical-session.target" ];
        PartOf = [ "graphical-session.target" ];
      };
      Service = {
        ExecStart = "${pkgs.udiskie}/bin/udiskie --tray";
        Restart = "on-failure";
        RestartSec = "2s";
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };

    blueman-applet = {
      Unit = {
        Description = "Blueman Bluetooth applet";
        After = [ "graphical-session.target" ];
        PartOf = [ "graphical-session.target" ];
      };
      Service = {
        ExecStart = "${pkgs.blueman}/bin/blueman-applet";
        Restart = "on-failure";
        RestartSec = "2s";
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };

    cliphist = {
      Unit = {
        Description = "Wayland clipboard history watcher";
        After = [ "graphical-session.target" ];
        PartOf = [ "graphical-session.target" ];
      };
      Service = {
        ExecStart = "${pkgs.wl-clipboard}/bin/wl-paste --watch ${pkgs.cliphist}/bin/cliphist store -max-items 100";
        Restart = "on-failure";
        RestartSec = "2s";
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };
  };

  # GTK replaces the image without changing its URI; watch the file instead.
  systemd.user.paths.wallpaper-portal = lib.mkIf osConfig.theme.runtime.enable {
    Unit = {
      Description = "Watch GTK Wallpaper portal image changes";
      After = [ "graphical-session.target" ];
      PartOf = [ "graphical-session.target" ];
    };
    Path = {
      PathChanged = "${config.xdg.configHome}/background";
      Unit = "wallpaper-portal.service";
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };
}
