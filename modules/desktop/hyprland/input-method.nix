{ osConfig, ... }:

{
  # Fcitx's profile and conf files are intentionally user-owned mutable state.
  # NixOS owns the package/addons; this unit owns session startup.
  systemd.user.services.fcitx5 = {
    Unit = {
      Description = "Fcitx 5 input method daemon";
      After = [ "graphical-session.target" ];
      PartOf = [ "graphical-session.target" ];
    };
    Service = {
      ExecStart = "${osConfig.i18n.inputMethod.package}/bin/fcitx5 -r";
      # Tray Restart exits successfully; systemd must relaunch the addon wrapper.
      Restart = "always";
      RestartSec = "2s";
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };
}
