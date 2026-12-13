{ config, pkgs, ... }:
let
  # Single alias set shared by zsh (primary) and bash (secondary).
  shellAliases = {
    ff = "fastfetch --config ~/.config/fastfetch/config.jsonc";
    ll = "eza -la --icons";
    gs = "git status";
    ".." = "cd ..";
    k = "kubectl";
    zed = "zeditor";
  };
in
{
  home = {
    packages = [ pkgs.blesh ];

    sessionPath = [ "$HOME/.cargo/bin" ];

    sessionVariables = {
      TERMINAL = "foot";
      SUPERPOWERS_DISABLE_TELEMETRY = "1";
    };

    file = {
      ".config/fastfetch/config.jsonc".source = ./config.jsonc;
    };
  };

  programs = {
    bash = {
      enable = true;
      enableCompletion = true;
      inherit shellAliases;
      initExtra = ''
        [[ $- == *i* ]] && source ${pkgs.blesh}/share/blesh/ble.sh
        export PATH="$HOME/.cargo/bin:$PATH"
      '';
    };

    zsh = {
      dotDir = config.home.homeDirectory;
      enable = true;
      autosuggestion.enable = true;
      syntaxHighlighting.enable = true;
      inherit shellAliases;
      history = {
        append = true;
        extended = true;
        share = true;
      };
    };

    # Full two-line prompt with the fixed Proxmox palette (not OS-theme derived).
    starship = {
      enable = true;
      enableZshIntegration = true;
      enableBashIntegration = true;

      settings = {
        add_newline = false;
        palette = "proxmox";

        format = "[╭─](bold accent) $os$hostname$directory$nix_shell$git_branch$git_status$fill$python$nodejs$cmd_duration$status\n[╰─](bold accent) $character ";

        character = {
          success_symbol = "[❯](bold accent) ";
          error_symbol = "[❯](bold error) ";
        };

        os = {
          disabled = false;
          style = "bold accent";
          format = "[$symbol]($style) ";
          symbols.Debian = "";
          symbols.NixOS = "";
        };

        hostname = {
          ssh_only = false;
          style = "bold accent";
          format = "[$hostname]($style) ";
        };

        directory = {
          style = "bold cyan";
          format = "[  $path]($style) ";
          truncation_length = 5;
          truncation_symbol = "";
          truncate_to_repo = false;
        };

        git_branch = {
          symbol = "";
          style = "bold warning";
          format = "[›](dimmed text) [$symbol $branch]($style) ";
        };

        git_status = {
          format = "[$all_status$ahead_behind]($style) ";
          style = "text";
          conflicted = "[󰞇 conflict](bold error) ";
          ahead = "[󰁝 ahead](bold success) ";
          behind = "[󰁅 behind](bold warning) ";
          diverged = "[󰹹 diverged](bold error) ";
          untracked = "[ ?](bold warning) ";
          stashed = "[󰏗 stash](bold purple) ";
          modified = "[ !](bold warning) ";
          staged = "[ +](bold success) ";
          renamed = "[󰑕 »](bold cyan) ";
          deleted = "[󰆴 ✘](bold error) ";
        };

        fill = {
          symbol = "─";
          style = "dimmed mantle";
        };

        python = {
          symbol = "";
          style = "bold purple";
          format = "[ $symbol $version ]($style)";
        };

        nodejs = {
          symbol = "";
          style = "bold success";
          format = "[ $symbol $version ]($style)";
        };

        nix_shell = {
          style = "bold purple";
        };

        cmd_duration = {
          min_time = 1000;
          style = "bold cyan";
          format = "[ 󰅐 $duration ]($style)";
        };

        status = {
          disabled = false;
          format = "[ $symbol$status ]($style) ";
          style = "bold error";
          symbol = "✘ ";
        };

        palettes.proxmox = {
          accent = "#89b4fa";
          cyan = "#89dceb";
          warning = "#f9e2af";
          text = "#cdd6f4";
          error = "#f38ba8";
          success = "#a6e3a1";
          purple = "#cba6f7";
          mantle = "#181825";
        };
      };
    };

    zoxide = {
      enable = true;
      enableZshIntegration = true;
      enableBashIntegration = true;
    };

    fzf = {
      enable = true;
      enableZshIntegration = true;
      enableBashIntegration = true;
      defaultCommand = "fd --type f --hidden --exclude .git";
      defaultOptions = [
        "--height 40%"
        "--layout=reverse"
        "--border"
        "--info=inline"
        "--prompt=> "
        "--color=fg:#cdd6f4,bg:#181825,hl:#89b4fa,fg+:#cdd6f4,bg+:#1e1e2e,hl+:#89b4fa,info:#cba6f7,prompt:#89b4fa,pointer:#89b4fa,marker:#a6e3a1,spinner:#f38ba8,header:#89dceb"
      ];
    };

    direnv = {
      enable = true;
      nix-direnv.enable = true;
      enableBashIntegration = true;
      enableZshIntegration = true;
    };
  };
}
