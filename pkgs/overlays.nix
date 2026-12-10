_final: prev: {
  # Remove the applet service/autostart from the system package; Home Manager
  # starts the applet explicitly with the same build.
  blueman = prev.callPackage ../pkgs/blueman {
    inherit (prev) blueman;
  };
}

# fcitx5 is not an overlay: its wrapper depends on the configured addon list,
# so the desktop module overrides `i18n.inputMethod.package` instead.
