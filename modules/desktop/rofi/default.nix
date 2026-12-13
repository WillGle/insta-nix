{
  config,
  lib,
  pkgs,
  ...
}:
let
  themeGeneratedDir = "${config.xdg.configHome}/theme/generated/current";
  generatedLink = path: config.lib.file.mkOutOfStoreSymlink "${themeGeneratedDir}/${path}";

  scripts = import ../../lib/mk-home-script.nix {
    inherit pkgs lib;
    defaultDir = ./.;
  };
  inherit (scripts) mkScript scriptFile;

  # Local replacement for the upstream rofi-keybinds: grouped by app
  # (sway/tmux/nvim/shell) and parsed from the deployed configs.
  keybinds = mkScript {
    name = "rofi-keybinds";
    runtimeInputs = with pkgs; [
      coreutils
      gawk
      gnugrep
      gnused
      rofi
    ];
  };
in
{
  home.file.".local/bin/rofi-keybinds" = scriptFile keybinds;

  xdg.configFile = {
    "rofi/config.rasi".source = ./assets/config.rasi;
    "rofi/calc.rasi".text = ''
      @theme "~/.config/rofi/theme.rasi"

      window { width: 45%; }
      listview { columns: 1; lines: 6; }
    '';
    "rofi/emoji.rasi".text = ''
      @theme "~/.config/rofi/theme.rasi"

      window { width: 64%; }
      listview { columns: 4; lines: 6; }
      element { padding: 7px 10px; }
    '';
    "rofi/launcher.rasi".source = ./assets/launcher.rasi;
    "rofi/keybinds.rasi".source = ./assets/keybinds.rasi;
    "rofi/power.rasi".text = ''
      @theme "~/.config/rofi/theme.rasi"

      window { width: 24%; }
      mainbox {
        children: [ message, listview ];
        spacing: 5px;
        padding: 6px;
      }
      listview {
        columns: 2;
        lines: 3;
        fixed-height: false;
        spacing: 4px;
      }
      element { padding: 6px 8px; spacing: 6px; }
      element-icon { size: 1.1em; }
    '';
    "rofi/theme.rasi".source = generatedLink "rofi.rasi";
    "rofi/window.rasi".source = ./assets/window.rasi;

    "rofi/screen-rec.rasi".source = ./assets/screen-rec.rasi;
  };
}
