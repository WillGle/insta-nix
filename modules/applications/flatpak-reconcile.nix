{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib)
    getExe
    mkIf
    mkOption
    optionals
    types
    ;

  cfg = config.instaNix.flatpak.reconcile;
  inventory = config.instaNix.flatpak;

  mkScript = import ../../lib/mk-script.nix {
    inherit pkgs lib;
    defaultDir = ./assets;
  };

  reconciler = mkScript {
    name = "flatpak-reconcile";
    file = "flatpak-reconcile.sh";
    runtimeInputs = with pkgs; [
      coreutils
      gnugrep
      gawk
      jq
      util-linux
    ];
    vars = {
      defaultManifestPath = cfg.manifestPath;
      defaultSystemStateDir = cfg.systemStateDir;
      defaultMaxAttempts = cfg.maxAttempts;
      defaultBackoffSeconds = cfg.backoffSeconds;
      flatpakPackage = "${config.services.flatpak.package}/bin/flatpak";
    };
  };

  hasUserApps = lib.any (app: app.enable && app.scope == "user") inventory.apps;
  hasSystemApps = lib.any (app: app.enable && app.scope == "system") inventory.apps;
in
{
  imports = [ ./flatpak.nix ];

  options.instaNix.flatpak.reconcile = {
    enable = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Enable the separate Flatpak reconciliation service and timer. This
        never runs during NixOS activation; network failures cannot fail a
        switch or graphical session startup.
      '';
    };

    manifestPath = mkOption {
      type = types.str;
      default = "/etc/insta-nix/flatpak/manifest.json";
      description = "Path to the Nix-generated Flatpak inventory manifest.";
    };

    systemStateDir = mkOption {
      type = types.str;
      default = "/var/lib/insta-nix/flatpak";
      description = "Persistent status and lock directory for system scope.";
    };

    maxAttempts = mkOption {
      type = types.ints.positive;
      default = 3;
      description = "Bounded attempts per network operation.";
    };

    backoffSeconds = mkOption {
      type = types.ints.unsigned;
      default = 5;
      description = "Initial retry delay in seconds; doubled up to 60 seconds.";
    };

    package = mkOption {
      type = types.package;
      readOnly = true;
      default = reconciler;
      description = "The flatpak-reconcile command.";
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.manifestPath != "";
        message = "instaNix.flatpak.reconcile.manifestPath must not be empty.";
      }
      {
        assertion = cfg.systemStateDir != "";
        message = "instaNix.flatpak.reconcile.systemStateDir must not be empty.";
      }
    ];

    # Expose the same command for owner-run --plan and --status. It never
    # installs anything unless --apply is passed.
    environment.systemPackages = [ reconciler ];

    systemd.services.flatpak-reconcile-system = mkIf hasSystemApps {
      description = "Reconcile approved system-scope Flatpak refs";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${getExe reconciler} --system --apply";
        Nice = 10;
        IOSchedulingClass = "idle";
        UMask = "0077";
        # Do not add Restart=. Retries are bounded inside the reconciler and a
        # failed network request must not affect NixOS switch or boot targets.
      };
    };

    systemd.timers.flatpak-reconcile-system = mkIf hasSystemApps {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "3min";
        OnUnitActiveSec = "12h";
        RandomizedDelaySec = "5min";
      };
    };

    home-manager.users.${config.primaryUser.username}.imports = optionals hasUserApps [
      ./flatpak-reconcile-home.nix
    ];
  };
}
