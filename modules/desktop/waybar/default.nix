{
  config,
  lib,
  osConfig,
  pkgs,
  ...
}:
let
  inherit (osConfig.theme) signal;
  themeAccent = osConfig.theme.colors.accent;
  themeGeneratedDir = "${config.xdg.configHome}/theme/generated";

  scripts = import ../../../lib/mk-home-script.nix {
    inherit pkgs lib;
    defaultDir = ./assets;
  };
  inherit (scripts) mkScript scriptFile;

  networkLib = ../lib/network.sh;
  configDir = "${config.xdg.configHome}/waybar";
  reloadWaybar = ''
    if ${pkgs.systemd}/bin/systemctl --user is-active --quiet waybar.service; then
      ${pkgs.systemd}/bin/systemctl --user reload waybar.service
    fi
  '';
  startWaybar = pkgs.writeShellScript "start-waybar" ''
    if [ "''${XDG_CURRENT_DESKTOP:-}" = sway ]; then
      exec ${config.programs.waybar.package}/bin/waybar -c "${configDir}/config.sway.jsonc"
    fi
    exec ${config.programs.waybar.package}/bin/waybar
  '';
in

{
  programs.waybar = {
    enable = true;
    systemd.enable = true;
  };

  wayland.systemd.target = "graphical-session.target";

  systemd.user.services.waybar = {
    Unit.PartOf = lib.mkForce [ "graphical-session.target" ];
    Install.WantedBy = lib.mkForce [ "graphical-session.target" ];
    Service.ExecStart = lib.mkForce (toString startWaybar);
  };

  xdg.configFile = {
    "waybar/config.jsonc" = {
      source = ./assets/config.jsonc;
      onChange = reloadWaybar;
    };
    "waybar/config.sway.jsonc" = {
      text = builtins.replaceStrings [ ''"hyprland/workspaces",'' ] [ ''"sway/workspaces",'' ] (
        builtins.readFile ./assets/config.jsonc
      );
      onChange = reloadWaybar;
    };
    "waybar/style.css".text = ''
      @import url("file://${themeGeneratedDir}/waybar.css");
    '';
  };

  home.file = {
    ".local/bin/bluetooth-gui" = scriptFile (mkScript {
      name = "bluetooth-gui";
      runtimeInputs = with pkgs; [
        blueman
      ];
    });

    ".local/bin/waybar-memory-info" = scriptFile (mkScript {
      name = "waybar-memory-info";
      runtimeInputs = with pkgs; [
        coreutils
        findutils
        gawk
        gnused
        jq
        libnotify
        procps
      ];
      vars = { inherit themeAccent; };
    });
    ".local/bin/waybar-disk-info" = scriptFile (mkScript {
      name = "waybar-disk-info";
      runtimeInputs = with pkgs; [
        coreutils
        gawk
        jq
        procps
      ];
      vars = { inherit themeAccent; };
    });
    ".local/bin/waybar-network-info" = scriptFile (mkScript {
      name = "waybar-network-info";
      vars = {
        inherit themeAccent;
        menuLib = "${../rofi/lib/menu.sh}";
        networkLib = "${networkLib}";
      };
      # Use busctl: bluetoothctl creates advertisement monitors on each poll,
      # flooding bluetoothd's journal.
      runtimeInputs = with pkgs; [
        coreutils
        gawk
        gnugrep
        gnused
        iproute2
        jq
        networkmanager
        systemd
        wireguard-tools
      ];
      excludeShellChecks = [ "SC2034" ];
    });
    ".local/bin/waybar-power-monitor" = scriptFile (mkScript {
      name = "waybar-power-monitor";
      runtimeInputs = with pkgs; [
        coreutils
        findutils
        gawk
        gnused
        procps
        util-linux
      ];
      vars = {
        inherit themeAccent;
        signalWarning = signal.warning;
        signalEco = signal.eco;
      };
      excludeShellChecks = [ "SC2034" ];
    });
    ".local/bin/waybar-systemd-failed" = scriptFile (mkScript {
      name = "waybar-systemd-failed";
      runtimeInputs = with pkgs; [
        coreutils
        gawk
        gnused
        jq
        systemd
      ];
      vars = {
        menuLib = "${../rofi/lib/menu.sh}";
        signalOk = signal.ok;
        signalWarning = signal.warning;
        signalCritical = signal.critical;
      };
    });
  };
}
