{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.instaNix.backup;

  mkSystemScript = import ../../../lib/mk-script.nix {
    inherit pkgs lib;
    defaultDir = ./assets;
  };

  instaNixData = mkSystemScript {
    name = "insta-nix-data";
    dir = ../../../install;
    file = "data.sh";
    runtimeInputs = with pkgs; [
      bash
      coreutils
      findutils
      gnugrep
      gnused
      jq
      restic
      util-linux
    ];
  };

  manifestFile = pkgs.writeText "insta-nix-backup-manifest.json" (builtins.toJSON cfg.manifest);
  etcPath = lib.removePrefix "/etc/" cfg.manifestPath;

  restoreDrill = mkSystemScript {
    name = "insta-nix-restore-drill";
    file = "restore-drill.sh";
    runtimeInputs = with pkgs; [
      bash
      coreutils
      jq
      util-linux
    ];
  };

  appSnapshot = mkSystemScript {
    name = "insta-nix-app-snapshot";
    file = "app-snapshot.sh";
    runtimeInputs = with pkgs; [
      bash
      coreutils
      findutils
      gnugrep
      gnused
      jq
      sqlite
      util-linux
    ];
  };
  applicationsManifest = {
    schema = 1;
    applications = map (app: {
      inherit (app)
        name
        kind
        consistency
        enabled
        required
        source
        database
        home
        stateDirectory
        appId
        command
        args
        output
        ownerApproved
        sourceIsExport
        ;
    }) cfg.applications;
  };
  applicationsManifestFile = pkgs.writeText "insta-nix-backup-applications.json" (
    builtins.toJSON applicationsManifest
  );
  applicationsEtcPath = lib.removePrefix "/etc/" cfg.applicationsManifestPath;
  appSnapshotStaging = "/run/insta-nix-backup/app-snapshots";

  repositoryKind = cfg.manifest.repositoryKind;
  isLocal = repositoryKind == "local";
  localRepository = cfg.manifest.local.localRepository;
  localMountPoint = cfg.manifest.local.mountPoint;
  localDevice = cfg.manifest.local.device;
  localFsType = cfg.manifest.local.fsType;

  llmModelRoot = config.instaNix.llm.modelRoot or null;
  defaultExcludes = [
    "**/.cache"
    "**/cache"
    "**/Cache"
    "**/__pycache__"
    "**/.pytest_cache"
    "**/.mypy_cache"
    "**/node_modules"
    "**/target"
    "**/dist"
    "**/build"
    "**/.direnv"
    "**/result"
    "**/Downloads"
    "**/Downloads/**"
    "/nix/store"
    "/nix/store/**"
    "**/lmstudio-models"
    "**/lmstudio-models/**"
    "**/*.gguf"
    "**/*.safetensors"
  ]
  ++ lib.optionals (llmModelRoot != null) [
    llmModelRoot
    "${llmModelRoot}/**"
  ];
  serviceExcludes = (if cfg.useDefaultExcludes then defaultExcludes else [ ]) ++ cfg.excludes;

  sortedSources = lib.sort (left: right: left.name < right.name) cfg.manifest.sources;
in
{
  imports = [ ./options.nix ];

  config = {
    instaNix.backup.package = instaNixData;
    instaNix.backup.appSnapshotPackage = appSnapshot;

    environment = {
      systemPackages = [
        instaNixData
        appSnapshot
        restoreDrill
        pkgs.restic
      ];
      etc = {
        ${etcPath}.source = manifestFile;
        ${applicationsEtcPath}.source = applicationsManifestFile;
      };
    };

    systemd = {
      tmpfiles.rules = [
        "d /var/lib/insta-nix 0755 root root -"
        "d /var/lib/insta-nix/backup 0755 root root -"
        "d /var/cache/insta-nix 0700 root root -"
        "d /var/cache/insta-nix/restic 0700 root root -"
        "d /run/insta-nix-backup 0755 root root -"
        "d /run/insta-nix-backup/app-snapshots 0700 root root -"
        "d /var/lib/insta-nix/restore-drills 0700 root root -"
      ];

      services = {
        insta-nix-backup = lib.mkIf cfg.enable {
          description = "Scheduled Restic backup of the explicit insta-nix source allowlist";
          after = [
            "local-fs.target"
            "network-online.target"
            "sops-install-secrets.service"
          ];
          wants = [ "network-online.target" ];
          requires = [ "sops-install-secrets.service" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = false;
            Restart = "no";
            Nice = 19;
            IOSchedulingClass = "idle";
            IOSchedulingPriority = 7;
            NoNewPrivileges = true;
            PrivateTmp = true;
            ProtectSystem = "strict";
            ProtectHome = "read-only";
            RestrictSUIDSGID = true;
            UMask = "0077";
            StateDirectory = "insta-nix";
            StateDirectoryMode = "0755";
            CacheDirectory = "insta-nix";
            CacheDirectoryMode = "0700";
            RuntimeDirectory = "insta-nix-backup";
            RuntimeDirectoryMode = "0755";
            ReadWritePaths = [
              "/var/lib/insta-nix"
              "/var/cache/insta-nix"
              cfg.cacheDirectory
              "/run/insta-nix-backup"
              (lib.dirOf cfg.statusPath)
              (lib.dirOf cfg.lockPath)
            ]
            ++ lib.optional isLocal localRepository;
            Environment = [
              "RESTIC_REPOSITORY=${cfg.repository}"
              "RESTIC_PASSWORD_FILE=${cfg.passwordFile}"
              "RESTIC_CACHE_DIR=${cfg.cacheDirectory}"
              "INSTA_NIX_BACKUP_STATUS=${cfg.statusPath}"
              "INSTA_NIX_BACKUP_JSON=1"
              "INSTA_NIX_BACKUP_LOCK=${cfg.lockPath}"
              "INSTA_NIX_BACKUP_RETRIES=${toString cfg.retryAttempts}"
              "INSTA_NIX_BACKUP_RETRY_DELAY=${toString cfg.retryDelaySec}"
              "INSTA_NIX_BACKUP_REMOTE_APPROVED=${lib.boolToString cfg.remoteApproved}"
              "INSTA_NIX_BACKUP_TEST_FIXTURE=0"
              "INSTA_NIX_VAULT_MOUNT=${cfg.vaultMount}"
              "INSTA_NIX_BACKUP_CHECK_STATUS=${cfg.checkStatusPath}"
              "INSTA_NIX_BACKUP_KEEP_DAILY=${toString cfg.retention.daily}"
              "INSTA_NIX_BACKUP_KEEP_WEEKLY=${toString cfg.retention.weekly}"
              "INSTA_NIX_BACKUP_KEEP_MONTHLY=${toString cfg.retention.monthly}"
              "INSTA_NIX_BACKUP_PRUNE_APPROVED=${
                lib.boolToString (cfg.retention.prune && cfg.retention.pruneApproved)
              }"
            ]
            ++ lib.optional (cfg.repositoryId != null) "INSTA_NIX_BACKUP_REPOSITORY_ID=${cfg.repositoryId}"
            ++ lib.optional (cfg.vaultDevice != null) "INSTA_NIX_VAULT_DEVICE=${cfg.vaultDevice}"
            ++ lib.optionals isLocal [
              "INSTA_NIX_BACKUP_EXPECTED_MOUNT=${localMountPoint}"
              "INSTA_NIX_BACKUP_EXPECTED_DEVICE=${localDevice}"
              "INSTA_NIX_BACKUP_EXPECTED_FSTYPE=${localFsType}"
            ];
            ExecStart = lib.escapeShellArgs (
              [
                "${appSnapshot}/bin/insta-nix-app-snapshot"
                "backup"
                "--applications"
                cfg.applicationsManifestPath
                "--staging-root"
                appSnapshotStaging
                "--data"
                "${instaNixData}/bin/insta-nix-data"
                "--"
              ]
              ++ lib.concatMap (exclude: [
                "--exclude"
                exclude
              ]) serviceExcludes
              ++ lib.concatMap (
                source:
                if source.required then
                  [ source.path ]
                else
                  [
                    "--optional-source"
                    source.path
                  ]
              ) sortedSources
            );
          };
        };

        insta-nix-backup-check = lib.mkIf cfg.enable {
          description = "C04 weekly full Restic integrity check";
          after = [
            "local-fs.target"
            "network-online.target"
            "sops-install-secrets.service"
          ];
          wants = [ "network-online.target" ];
          requires = [ "sops-install-secrets.service" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = false;
            Restart = "no";
            Nice = 19;
            IOSchedulingClass = "idle";
            IOSchedulingPriority = 7;
            NoNewPrivileges = true;
            PrivateTmp = true;
            ProtectSystem = "strict";
            ProtectHome = "read-only";
            RestrictSUIDSGID = true;
            UMask = "0077";
            StateDirectory = "insta-nix";
            CacheDirectory = "insta-nix";
            RuntimeDirectory = "insta-nix-backup";
            ReadWritePaths = [
              (lib.dirOf cfg.checkStatusPath)
              (lib.dirOf cfg.lockPath)
              "/var/cache/insta-nix"
            ]
            ++ lib.optional isLocal localRepository;
            Environment = [
              "RESTIC_REPOSITORY=${cfg.repository}"
              "RESTIC_PASSWORD_FILE=${cfg.passwordFile}"
              "RESTIC_CACHE_DIR=${cfg.cacheDirectory}"
              "RESTIC_REPOSITORY_FILE="
              "INSTA_NIX_BACKUP_CHECK_STATUS=${cfg.checkStatusPath}"
              "INSTA_NIX_BACKUP_LOCK=${cfg.lockPath}"
              "INSTA_NIX_BACKUP_JSON=1"
              "INSTA_NIX_BACKUP_TEST_FIXTURE=0"
            ]
            ++ lib.optional (cfg.repositoryId != null) "INSTA_NIX_BACKUP_REPOSITORY_ID=${cfg.repositoryId}"
            ++ lib.optionals isLocal [
              "INSTA_NIX_BACKUP_EXPECTED_MOUNT=${localMountPoint}"
              "INSTA_NIX_BACKUP_EXPECTED_DEVICE=${localDevice}"
              "INSTA_NIX_BACKUP_EXPECTED_FSTYPE=${localFsType}"
            ];
            ExecStart = lib.escapeShellArgs [
              "${instaNixData}/bin/insta-nix-data"
              "check"
              "--json"
              "--status"
              cfg.checkStatusPath
            ];
          };
        };

        insta-nix-restore-drill = lib.mkIf cfg.enable {
          description = "C04 monthly explicit-ID staged restore drill";
          after = [
            "local-fs.target"
            "network-online.target"
            "sops-install-secrets.service"
            "insta-nix-backup-check.service"
          ];
          wants = [ "network-online.target" ];
          requires = [ "sops-install-secrets.service" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = false;
            Restart = "no";
            Nice = 19;
            IOSchedulingClass = "idle";
            IOSchedulingPriority = 7;
            NoNewPrivileges = true;
            PrivateTmp = true;
            ProtectSystem = "strict";
            ProtectHome = "read-only";
            RestrictSUIDSGID = true;
            UMask = "0077";
            StateDirectory = "insta-nix";
            CacheDirectory = "insta-nix";
            RuntimeDirectory = "insta-nix-backup";
            ReadWritePaths = [
              cfg.restoreDrillStagingRoot
              (lib.dirOf cfg.restoreDrillStatusPath)
              (lib.dirOf cfg.lockPath)
              "/var/cache/insta-nix"
            ]
            ++ lib.optional isLocal localRepository;
            Environment = [
              "RESTIC_REPOSITORY=${cfg.repository}"
              "RESTIC_PASSWORD_FILE=${cfg.passwordFile}"
              "RESTIC_CACHE_DIR=${cfg.cacheDirectory}"
              "INSTA_NIX_DATA=${instaNixData}/bin/insta-nix-data"
              "INSTA_NIX_BACKUP_STATUS=${cfg.statusPath}"
              "INSTA_NIX_BACKUP_CHECK_STATUS=${cfg.checkStatusPath}"
              "INSTA_NIX_RESTORE_DRILL_STATUS=${cfg.restoreDrillStatusPath}"
              "INSTA_NIX_RESTORE_DRILL_STAGING_ROOT=${cfg.restoreDrillStagingRoot}"
              "INSTA_NIX_BACKUP_LOCK=${cfg.lockPath}"
              "INSTA_NIX_BACKUP_TEST_FIXTURE=0"
            ]
            ++ lib.optional (cfg.repositoryId != null) "INSTA_NIX_BACKUP_REPOSITORY_ID=${cfg.repositoryId}"
            ++ lib.optionals isLocal [
              "INSTA_NIX_BACKUP_EXPECTED_MOUNT=${localMountPoint}"
              "INSTA_NIX_BACKUP_EXPECTED_DEVICE=${localDevice}"
              "INSTA_NIX_BACKUP_EXPECTED_FSTYPE=${localFsType}"
            ];
            ExecStart = "${restoreDrill}/bin/insta-nix-restore-drill";
          };
        };

      };

      timers = {
        insta-nix-backup = lib.mkIf cfg.enable {
          description = "Daily proposed schedule for insta-nix-backup";
          wantedBy = [ "timers.target" ];
          after = [ "local-fs.target" ];
          timerConfig = {
            Unit = "insta-nix-backup.service";
            OnCalendar = cfg.schedule;
            Persistent = true;
            FixedRandomDelay = true;
            RandomizedDelaySec = "${toString cfg.randomizedDelaySec}s";
            AccuracySec = "1m";
          };
        };

        insta-nix-backup-check = lib.mkIf cfg.enable {
          description = "C04 weekly full integrity check";
          wantedBy = [ "timers.target" ];
          after = [ "local-fs.target" ];
          timerConfig = {
            Unit = "insta-nix-backup-check.service";
            OnCalendar = cfg.checkSchedule;
            Persistent = true;
            FixedRandomDelay = true;
            RandomizedDelaySec = "${toString cfg.checkRandomizedDelaySec}s";
            AccuracySec = "1m";
          };
        };

        insta-nix-restore-drill = lib.mkIf cfg.enable {
          description = "C04 monthly staged restore drill";
          wantedBy = [ "timers.target" ];
          after = [ "local-fs.target" ];
          timerConfig = {
            Unit = "insta-nix-restore-drill.service";
            OnCalendar = cfg.restoreDrillSchedule;
            Persistent = true;
            FixedRandomDelay = true;
            RandomizedDelaySec = "${toString cfg.restoreDrillRandomizedDelaySec}s";
            AccuracySec = "1m";
          };
        };
      };
    };
  };
}
