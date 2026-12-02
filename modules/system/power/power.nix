{
  services = {
    power-profiles-daemon.enable = true;

    logind.settings.Login = {
      HandleLidSwitch = "suspend";
      HandleLidSwitchExternalPower = "ignore";
      HandleLidSwitchDocked = "ignore";
    };
    # native-power-profile and power-profiles-daemon own AMD power policy.
    # cpupower-gui replayed a persisted 3.8 GHz cap after profile changes.
    cpupower-gui.enable = false;
  };

  zramSwap = {
    enable = true;
    algorithm = "zstd";
    priority = 100;
  };
}
