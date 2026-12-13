{
  lib,
  osConfig,
  pkgs,
  ...
}:

let
  inherit (osConfig.theme) colors;
  username = osConfig.primaryUser.username;

  scripts = import ../lib/mk-home-script.nix {
    inherit pkgs lib;
    defaultDir = ./.;
  };

  tmuxGit = scripts.mkScript {
    name = "tmux-git";
    runtimeInputs = with pkgs; [
      coreutils
      git
    ];
  };

  tmuxSysinfo = scripts.mkScript {
    name = "tmux-sysinfo";
    runtimeInputs = with pkgs; [
      coreutils
      gawk
      networkmanager
    ];
  };

  tmuxWindowIcon = scripts.mkScript {
    name = "tmux-window-icon";
  };

  tmuxGitBin = lib.getExe tmuxGit;
  tmuxSysinfoBin = lib.getExe tmuxSysinfo;
  tmuxWindowIconBin = lib.getExe tmuxWindowIcon;

  separatorColor = "#30363d";

  # Keep terminal colours static so tmux matches foot; desktop chrome may
  # continue to follow the wallpaper independently.
  dashboardSession = "#[bg=${colors.mantle},fg=${colors.accent},bold]  󰆍 #S #[bg=${colors.base}] ";
  dashboardHost = "#[fg=${colors.text}]  󰒋 ${username}@#H";
  dashboardHostResponsive = "#{?#{e|>=:#{client_width},150},${dashboardHost},}";
  dashboardPath = "#[fg=${colors.accent}]  󰉋 #{b:pane_current_path}";
  dashboardGit = "#[fg=${colors.purple}] #(${tmuxGitBin} #{q:pane_current_path})";
  dashboardMemory = "#[fg=${colors.subtext}]  󰍛 #(${tmuxSysinfoBin} memory)";
  dashboardLoad = "#[fg=${colors.subtext}]  󰾆 #(${tmuxSysinfoBin} load)";
  dashboardDisk = "#[fg=${colors.subtext}]  󰋊 #(${tmuxSysinfoBin} disk)";
  dashboardNetwork = "#[fg=${colors.cyan}]  󰖟 #(${tmuxSysinfoBin} network)";
  dashboardSystem = "${dashboardMemory}${dashboardLoad}${dashboardDisk}${dashboardNetwork}";
  dashboardSystemResponsive = "#{?#{e|>=:#{client_width},150}, #[fg=${separatorColor}]│ ${dashboardSystem},}";
  dashboardModes = "#{?client_prefix,#[bg=${colors.warning},fg=${colors.base},bold] PREFIX ,}#{?pane_in_mode,#[bg=${colors.purple},fg=${colors.base},bold] COPY ,}#{?pane_synchronized,#[bg=${colors.cyan},fg=${colors.base},bold] SYNC ,}";
  dashboardClock = "#[fg=${colors.text}]  󰥔 %H:%M";
  dashboardRight = "${dashboardPath}${dashboardGit}${dashboardSystemResponsive} #[fg=${separatorColor}]│ ${dashboardModes}${dashboardClock}";

  dashboardWindowIcon = "#(${tmuxWindowIconBin} #{pane_current_command})";
  dashboardWindowFlags = "#{?window_activity_flag,#[fg=${colors.warning}]●,#[fg=${colors.mantle}]●}#{?#{==:#{window_panes},1},, #[fg=${colors.cyan}]▥#{window_panes}}";
  dashboardWindowFormat = "#[fg=${colors.subtext},bg=${colors.mantle}] #I  ${dashboardWindowIcon} #W ${dashboardWindowFlags} #[bg=${colors.base}] ";
  dashboardWindowCurrentFormat = "#[fg=${colors.base},bg=${colors.accent},bold] #I  ${dashboardWindowIcon} #W #{?window_bell_flag,#[fg=${colors.error}]●,#[fg=${colors.accent}]●}#{?#{==:#{window_panes},1},, #[fg=${colors.base}]▥#{window_panes}}#{?window_zoomed_flag, #[fg=${colors.base}]󰁌,} #[bg=${colors.base}] ";
in
{
  home.file = {
    ".local/bin/tmux-git" = scripts.scriptFile tmuxGit;
    ".local/bin/tmux-sysinfo" = scripts.scriptFile tmuxSysinfo;
    ".local/bin/tmux-window-icon" = scripts.scriptFile tmuxWindowIcon;
  };

  programs = {
    foot = {
      enable = true;
      settings = {
        main = {
          term = "foot";
          # Pin the shell instead of inheriting a possibly stale session
          # $SHELL (set at login time, before any later shell switch).
          shell = lib.getExe pkgs.zsh;
          font = "${osConfig.theme.fonts.mono.family}:size=${toString osConfig.theme.fonts.mono.size}";
          pad = "15x15";
        };

        colors-dark = {
          alpha = 0.99;
          background = lib.removePrefix "#" osConfig.theme.colors.base;
          foreground = lib.removePrefix "#" osConfig.theme.colors.text;
          regular0 = lib.removePrefix "#" osConfig.theme.colors.mantle;
          regular1 = lib.removePrefix "#" osConfig.theme.colors.error;
          regular2 = lib.removePrefix "#" osConfig.theme.colors.success;
          regular3 = lib.removePrefix "#" osConfig.theme.colors.warning;
          regular4 = lib.removePrefix "#" osConfig.theme.colors.accent;
          regular5 = lib.removePrefix "#" osConfig.theme.colors.purple;
          regular6 = lib.removePrefix "#" osConfig.theme.colors.cyan;
          regular7 = lib.removePrefix "#" osConfig.theme.colors.text;
        };
      };
    };

    yazi = {
      enable = true;
      # zsh/bash integrations stay enabled (upstream defaults).
      enableFishIntegration = false;
      shellWrapperName = "yy";
      settings = {
        mgr = {
          show_hidden = true;
          sort_by = "mtime";
          sort_dir_first = true;
          linemode = "size";
        };
        preview = {
          max_width = 1000;
          max_height = 1000;
        };
        # Use MIME defaults via xdg-open; the default mpv command is unavailable.
        open.prepend_rules = [
          {
            mime = "{audio,video}/*";
            use = [
              "open"
              "reveal"
            ];
          }
        ];
        # Raise both limits for 40 MP previews; magick uses them too.
        tasks = {
          image_alloc = 2147483648;
          image_bound = [
            40000
            40000
          ];
        };
        # Use magick with libraw for RAW files. Match names because MIME
        # detection misses CR3 or reports TIFF for NEF, ARW, and DNG.
        plugin =
          let
            raw = "*.{cr2,CR2,cr3,CR3,crw,CRW,nef,NEF,arw,ARW,dng,DNG,raf,RAF,orf,ORF,rw2,RW2,pef,PEF,srw,SRW,x3f,X3F}";
          in
          {
            prepend_preloaders = [
              {
                mime = raw;
                run = "magick";
              }
            ];
            prepend_previewers = [
              {
                mime = raw;
                run = "magick";
              }
            ];
          };
      };
      theme = {
        flavor = {
          use = "default";
        };
        mgr = {
          border_symbol = "│";
          hovered = {
            fg = "black";
            bg = osConfig.theme.colors.accent;
          };
          preview_hovered = {
            underline = true;
          };
        };
      };
    };

    tmux = {
      enable = true;
      prefix = "C-Space";
      baseIndex = 1;
      mouse = true;
      keyMode = "vi";
      escapeTime = 0;
      customPaneNavigationAndResize = true;
      resizeAmount = 5;

      terminal = "tmux-256color";

      plugins = with pkgs.tmuxPlugins; [
        resurrect # Save: Prefix + Ctrl-s; restore: Prefix + Ctrl-r
        yank # Copy to the system clipboard
      ];

      extraConfig = ''
        # Enable 24-bit True Color support
        set -as terminal-features ",foot*:RGB"

        # General UI settings
        set -g focus-follows-mouse on
        set -g status-position bottom
        set -g status-justify absolute-centre
        set -g status-interval 5
        set -g status-style "bg=${colors.base},fg=${colors.subtext}"
        set -g status-left-length 50
        set -g status-right-length 200
        set -g status-left "${dashboardSession}${dashboardHostResponsive}#[fg=${separatorColor}]│ "
        set -g status-right "${dashboardRight}"
        setw -g window-status-separator ""
        setw -g window-status-activity-style none
        setw -g window-status-bell-style none
        setw -g window-status-format "${dashboardWindowFormat}"
        setw -g window-status-current-format "${dashboardWindowCurrentFormat}"
        setw -g automatic-rename on

        set -g message-style "bg=${colors.mantle},fg=${colors.text}"
        set -g message-command-style "bg=${colors.mantle},fg=${colors.accent}"
        set -g mode-style "bg=${colors.accent},fg=${colors.base}"
        set -g clock-mode-colour "${colors.accent}"
        set -g pane-border-style "fg=${colors.mantle}"
        set -g pane-active-border-style "fg=${colors.accent}"
        set -g pane-border-lines single

        set -g renumber-windows on
        setw -g monitor-activity on
        set -g visual-activity off
        set -g visual-bell off

        # Keybindings
        # Layer contract: prefix is C-Space; plain Ctrl/Alt stay with apps.
        # Remove the old C-a prefix and vim-tmux-navigator root/copy bindings
        # when an existing server reloads this file.
        unbind C-a
        unbind -n C-h
        unbind -n C-j
        unbind -n C-k
        unbind -n C-l
        unbind -n 'C-\'
        unbind -T copy-mode-vi C-h
        unbind -T copy-mode-vi C-j
        unbind -T copy-mode-vi C-k
        unbind -T copy-mode-vi C-l
        unbind -T copy-mode-vi 'C-\'

        # Pane navigation is prefix+h/j/k/l (generated by the module); use
        # prefix+Tab for the old "last window" action.
        # --- Windows ---
        bind Tab last-window

        # --- Splits ---
        # Open new splits in current working directory
        bind | split-window -h -c "#{pane_current_path}"
        bind - split-window -v -c "#{pane_current_path}"
        unbind '"'
        unbind %

        # --- Session ---
        # Reload configuration
        bind r source-file ~/.config/tmux/tmux.conf \; display-message "Tmux config reloaded!"

        # Edit the Nix source of this config (generated file is read-only)
        bind E split-window -v -c "#{pane_current_path}" "nvim /etc/nixos/modules/cli/terminal.nix"

        # Window navigation: prefix+p/n cycle, prefix+Tab last window,
        # prefix+0-9 jump directly (tmux defaults, stated explicitly).
        bind p previous-window
        bind n next-window
      '';
    };
  };
}
