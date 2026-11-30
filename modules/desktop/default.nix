{
  config,
  lib,
  pkgs,
  ...
}:
let
  sddmTheme = pkgs.sddm-astronaut.override {
    themeConfig.Background = "/var/lib/sddm-wallpaper/background.jpg";
  };

  # Keep fcitx5 core and all addons on the stable package set. The GTK
  # immodule is loaded by the system GTK, and the immodule cache is generated
  # with the stable GTK/GLib stack.
  fcitx5Addons = with pkgs; [
    fcitx5-bamboo
    fcitx5-gtk
    kdePackages.fcitx5-qt
    libsForQt5.fcitx5-qt
  ];

  # Home Manager starts Fcitx; remove the competing XDG autostart launcher.
  fcitx5WithoutAutostart = pkgs.callPackage ../../pkgs/fcitx5 {
    inherit (config.i18n.inputMethod.fcitx5) addons;
  };
in
{
  imports = [
    ./theme
    ./packages.nix
    ./bluetooth.nix
    ./mime.nix
  ];

  home-manager.users.${config.primaryUser.username}.imports = [ ./home.nix ];

  services = {
    flatpak.enable = true;
    upower.enable = true;
    acpid.enable = true;
    udisks2.enable = true;
    gvfs.enable = true;

    xserver = {
      enable = true;

      xkb.layout = "us";

      excludePackages = with pkgs; [
        xterm
      ];

      desktopManager.xterm.enable = false;
    };

    displayManager = {
      sddm = {
        enable = true;
        wayland.enable = true;
        theme = "${sddmTheme}/share/sddm/themes/sddm-astronaut-theme";
        extraPackages = with pkgs; [
          kdePackages.qtmultimedia
          kdePackages.qtsvg
          kdePackages.qtvirtualkeyboard
          kdePackages.qt5compat
        ];
      };
      defaultSession = "hyprland";
    };

    pulseaudio.enable = false;
    pipewire = {
      enable = true;
      audio.enable = true;
      pulse.enable = true;
      alsa.enable = true;
      alsa.support32Bit = true;
      jack.enable = false;
      # Use upstream defaults for clocks, buffers, codecs, and device profiles.
      wireplumber = {
        enable = true;
        extraConfig = {
          "11-bluetooth-policy" = {
            "monitor.bluez.rules" = [
              {
                matches = [
                  {
                    "device.api" = "bluez5";
                  }
                ];
                actions = {
                  update-props = {
                    # Complete playback connections when only another profile is up.
                    "bluez5.auto-connect" = [ "a2dp_sink" ];
                  };
                };
              }
              {
                matches = [
                  {
                    "node.name" = "~bluez_output.*";
                  }
                ];
                actions = {
                  update-props = {
                    # Prefer Bluetooth playback without promoting sink monitors
                    # above physical microphones (source priorities start at 2000).
                    "priority.session" = 1500;
                  };
                };
              }
            ];
          };
        };
      };
    };
  };

  security.rtkit.enable = true;

  i18n.inputMethod = {
    enable = true;
    type = "fcitx5";
    fcitx5 = {
      addons = fcitx5Addons;
      waylandFrontend = true;
    };
  };

  i18n.inputMethod.package = lib.mkForce fcitx5WithoutAutostart;

  xdg.portal = {
    enable = true;
    wlr.enable = config.programs.sway.enable;
    extraPortals = with pkgs; [
      xdg-desktop-portal-hyprland
      xdg-desktop-portal-gtk
    ];
    config.common.default = [
      "hyprland"
      "gtk"
    ];
    config.common."org.freedesktop.impl.portal.Wallpaper" = [ "gtk" ];
  };

  qt = {
    enable = true;
    style = "adwaita-dark";
  };

  environment.sessionVariables = {
    QT_QPA_PLATFORM = "wayland;xcb";
    QT_FONT_DPI = "144";
    QT_SCALE_FACTOR = "1";
    QT_AUTO_SCREEN_SCALE_FACTOR = "0";
  };
  programs = {
    hyprland.enable = true;
    sway = {
      enable = true;
      # The Home Manager config starts the session target.
      extraPackages = [ ];
      extraSessionCommands = ''
        export XDG_CURRENT_DESKTOP=sway
        export XDG_SESSION_DESKTOP=sway
        export XDG_SESSION_TYPE=wayland
        export NIXOS_OZONE_WL=1
        export QT_IM_MODULE=fcitx
      '';
    };
    nix-ld.enable = true;
    nix-ld.libraries = with pkgs; [
      stdenv.cc.cc
      zlib
      fuse3
      icu
      nss
      openssl
      curl
      expat
      # OpenCode is installed from its upstream binary and reads the clipboard
      # through libwayland-client at runtime.
      wayland
      # X11 fallback for compositors without data-control support.
      libxcb
    ];
  };
}
