{
  # NixOS side of the rofi-apps feature. The upstream rofi-hub NixOS module
  # declares these options and installs the apps in the system profile.
  services.rofi-apps = {
    atomic-note.enable = true;
    calendar.enable = true;
    clipboard.enable = true;
    keybinds.enable = true;
    network.enable = true;
    screen-time.enable = true;
    menu.enable = true;
  };
}
