{
  # Home Manager side of the rofi-apps feature. Use this instead of the NixOS
  # module when the apps should live in the user profile. The upstream
  # rofi-hub Home Manager module declares these options.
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
