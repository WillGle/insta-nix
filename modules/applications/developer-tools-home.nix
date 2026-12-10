{
  config,
  lib,
  osConfig,
  ...
}:
let
  cfg = osConfig.instaNix.developerTools;
  hasTools = lib.any (entry: entry.enable) cfg.tools;
in
{
  # External tools are user-owned. The service runs in this user's systemd
  # manager with that manager's UID, HOME, and XDG environment. It never uses
  # sudo and never runs during activation. The timer exists only when at least
  # one approved tool is enabled, so an empty manifest leaves no periodic
  # network activity.
  config = lib.mkIf (cfg.enable && hasTools) {
    systemd.user.services.developer-tools-reconcile = {
      Unit.Description = "Reconcile approved external developer tools";
      Service = {
        Type = "oneshot";
        ExecStart = "${lib.getExe cfg.package} --apply";
        Environment = [
          "HOME=${config.home.homeDirectory}"
          "XDG_STATE_HOME=${config.xdg.stateHome}"
        ];
        Nice = 10;
        IOSchedulingClass = "idle";
        UMask = "0077";
        # No Restart=. Bounded retries live in the reconciler and an offline
        # machine must not delay boot or graphical session startup.
      };
    };

    systemd.user.timers.developer-tools-reconcile = {
      Unit.Description = "First-login and daily external developer-tool reconciliation";
      Timer = {
        OnStartupSec = "3min";
        OnUnitActiveSec = "24h";
        RandomizedDelaySec = "10min";
      };
      Install.WantedBy = [ "timers.target" ];
    };
  };
}
