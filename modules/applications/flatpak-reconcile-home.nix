{
  config,
  lib,
  osConfig,
  ...
}:
let
  cfg = osConfig.instaNix.flatpak.reconcile;
in
{
  # User scope is always handled by this user service. It runs inside the
  # user's systemd manager with that manager's UID, HOME, and XDG environment;
  # no root or sudo path is used. The timer is independent of
  # graphical-session.target, so a slow or offline network cannot delay login.
  systemd.user.services.flatpak-reconcile = {
    Unit.Description = "Reconcile approved user-scope Flatpak refs";
    Service = {
      Type = "oneshot";
      ExecStart = "${lib.getExe cfg.package} --user --apply";
      Environment = [
        "HOME=${config.home.homeDirectory}"
        "XDG_STATE_HOME=${config.xdg.stateHome}"
      ];
      Nice = 10;
      IOSchedulingClass = "idle";
      UMask = "0077";
    };
  };

  systemd.user.timers.flatpak-reconcile = {
    Unit.Description = "First-login and periodic user-scope Flatpak reconciliation";
    Timer = {
      OnStartupSec = "2min";
      OnUnitActiveSec = "12h";
      RandomizedDelaySec = "5min";
    };
    Install.WantedBy = [ "timers.target" ];
  };
}
