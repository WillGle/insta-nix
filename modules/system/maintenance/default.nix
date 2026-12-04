{
  config,
  lib,
  pkgs,
  ...
}:
let
  # One value, two consumers: journald enforces the cap continuously and the
  # timer reclaims space after bursts and on existing journals.
  journalMaxSize = "1G";
  monitor = pkgs.writeShellApplication {
    name = "insta-nix-health-monitor";
    runtimeInputs = with pkgs; [
      bash
      coreutils
      findutils
      gawk
      git
      gnugrep
      gnused
      iproute2
      jq
      smartmontools
      systemd
      util-linux
    ];
    text = ''
      report="$(bash ${../../../scripts/doctor.sh} --json)" || rc=$?
      printf '%s\n' "$report"
      [[ "''${rc:-0}" -eq 0 ]] || exit "$rc"
      printf '%s\n' "$report" | jq -e '[.checks[] | select(.status == "fail")] | length == 0' >/dev/null
    '';
  };
in
{
  options.instaNix.monitor.enable = lib.mkEnableOption "periodic read-only system health monitoring";

  config = {
    home-manager.users.${config.primaryUser.username}.imports = [ ./home.nix ];

    services.fstrim.enable = true;

    services.journald.extraConfig = ''
      SystemMaxUse=${journalMaxSize}
    '';

    systemd = {
      services.journal-maintenance = {
        description = "Vacuum the systemd journal to the configured size";
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${config.systemd.package}/bin/journalctl --vacuum-size=${journalMaxSize}";
          Nice = 19;
          IOSchedulingClass = "idle";
        };
      };

      services.insta-nix-health-monitor = lib.mkIf config.instaNix.monitor.enable {
        description = "Read-only Insta-Nix health assessment";
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${monitor}/bin/insta-nix-health-monitor";
          TimeoutStartSec = "2min";
          Nice = 19;
          IOSchedulingClass = "idle";
          NoNewPrivileges = true;
          ProtectSystem = "strict";
          ProtectHome = "read-only";
          PrivateTmp = true;
        };
      };

      timers.insta-nix-health-monitor = lib.mkIf config.instaNix.monitor.enable {
        description = "Periodic Insta-Nix health assessment";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "hourly";
          Persistent = true;
          RandomizedDelaySec = "5min";
        };
      };

      timers.journal-maintenance = {
        description = "Weekly systemd journal vacuum";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "weekly";
          Persistent = true;
          RandomizedDelaySec = "1h";
        };
      };
    };
  };
}
