_: {
  imports = [
    ./theme/home.nix
    ./session.nix
    ./input-method.nix
    ./sway/default.nix
    ./waybar/default.nix
    ./rofi/default.nix
  ];

  # Home Manager starts the applet from the same package build the system
  # uses. Keep the plugin list here, next to the rest of the desktop session.
  dconf.settings."org/blueman/general".plugin-list = [
    "NetUsage"
    "!ShowConnected"
    "!StatusIcon"
  ];
}
