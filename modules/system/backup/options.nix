{
  config,
  lib,
  ...
}:
let
  inherit (lib)
    mkOption
    types
    ;

  cfg = config.instaNix.backup;

  pathComponent = part: part != "" && part != "." && part != "..";
  isSafeAbsolutePath =
    path:
    lib.isString path
    && path != "/"
    && lib.hasPrefix "/" path
    && !(lib.hasInfix "//" path)
    && !(lib.hasPrefix "${builtins.storeDir}/" path)
    && lib.all pathComponent (lib.splitString "/" (lib.removeSuffix "/" (lib.removePrefix "/" path)));
  safeAbsolutePath = types.addCheck types.str isSafeAbsolutePath;
  runtimePath = types.addCheck safeAbsolutePath (path: !(lib.hasPrefix "${builtins.storeDir}/" path));

  remotePrefixes = [
    "sftp:"
    "rest:"
    "s3:"
    "b2:"
    "azure:"
    "gs:"
    "swift:"
    "rclone:"
  ];
  isRemoteRepository = repository: lib.any (prefix: lib.hasPrefix prefix repository) remotePrefixes;
  isLocalRepository =
    repository:
    repository != ""
    && (
      (isSafeAbsolutePath repository && repository != "/")
      || (lib.hasPrefix "local:/" repository && isSafeAbsolutePath (lib.removePrefix "local:" repository))
    );
  hasEmbeddedRepositoryCredentials =
    repository: builtins.match ".*://[^/@:]+:[^/@]*@.*" repository != null;
  repositoryValue =
    repository:
    repository == ""
    || (
      !(hasEmbeddedRepositoryCredentials repository)
      && (isLocalRepository repository || isRemoteRepository repository)
    );

  source = types.submodule {
    options = {
      path = mkOption {
        type = safeAbsolutePath;
        description = ''
          Canonicalizable absolute source path. No HOME expansion, Nix store,
          root, or `..` components are accepted. Runtime checks canonicalize
          symlinks and verify required/optional existence.
        '';
      };

      required = mkOption {
        type = types.bool;
        default = true;
        description = "Whether a missing source blocks a successful backup.";
      };

      consistency = mkOption {
        type = consistencyMode;
        default = "filesystem";
        description = "C03 consistency method for this enrolled source.";
      };

      description = mkOption {
        type = types.str;
        default = "";
        description = "Owner-facing explanation; never a credential.";
      };
    };
  };

  consistencyMode = types.enum [
    "filesystem"
    "flock"
    "sqlite-native"
    "sqlite-online"
    "app-native"
    "manual-export"
    "quiesced"
  ];

  applicationKind = types.enum [
    "atomic-note"
    "screen-time"
    "codex-lb"
    "sqlite"
    "flatpak"
    "custom"
    "manual-export"
    "filesystem"
  ];

  applicationName = types.strMatching "^[a-zA-Z0-9][a-zA-Z0-9._-]*$";
  relativeOutput = types.strMatching "^[a-zA-Z0-9][a-zA-Z0-9._/-]*$";

  application = types.submodule {
    options = {
      name = mkOption {
        type = applicationName;
        description = "Stable application inventory name.";
      };

      kind = mkOption {
        type = applicationKind;
        description = "Verified application adapter; no arbitrary shell string.";
      };

      consistency = mkOption {
        type = consistencyMode;
        description = "Per-application consistency method recorded in the manifest.";
      };

      enabled = mkOption {
        type = types.bool;
        default = false;
        description = "Explicit owner selection; disabled records document inventory only.";
      };

      required = mkOption {
        type = types.bool;
        default = true;
        description = "Failing required hook blocks snapshot success.";
      };

      source = mkOption {
        type = types.nullOr safeAbsolutePath;
        default = null;
        description = "Explicit application source or already-consistent export.";
      };

      database = mkOption {
        type = types.nullOr safeAbsolutePath;
        default = null;
        description = "Explicit SQLite DB path; WAL/shm are never copied independently.";
      };

      home = mkOption {
        type = types.nullOr safeAbsolutePath;
        default = null;
        description = "Application owner's home for native snapshot context.";
      };

      stateDirectory = mkOption {
        type = types.nullOr safeAbsolutePath;
        default = null;
        description = "Explicit application state directory.";
      };

      appId = mkOption {
        type = types.str;
        default = "";
        description = "Flatpak application ID; no app data directory is inferred from it.";
      };

      command = mkOption {
        type = types.str;
        default = "";
        description = "Absolute custom hook executable or verified app command; no shell.";
      };

      args = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Structured custom hook arguments; no credentials or shell.";
      };

      output = mkOption {
        type = relativeOutput;
        default = "";
        description = "Custom hook output relative to its owned staging directory.";
      };

      ownerApproved = mkOption {
        type = types.bool;
        default = false;
        description = "Owner approval for a safe manual-export source or quiesce mode.";
      };

      sourceIsExport = mkOption {
        type = types.bool;
        default = false;
        description = "Source is already application-consistent, not a live app directory.";
      };
    };
  };

  retention = types.submodule {
    options = {
      daily = mkOption {
        type = types.ints.positive;
        default = 7;
        description = "Approved daily snapshots to retain (O04 tier B).";
      };

      weekly = mkOption {
        type = types.ints.positive;
        default = 4;
        description = "Approved weekly snapshots to retain (O04 tier B).";
      };

      monthly = mkOption {
        type = types.ints.positive;
        default = 1;
        description = "Approved monthly snapshots to retain (O04 tier B).";
      };

      prune = mkOption {
        type = types.bool;
        default = false;
        description = "C04 opt-in policy marker; never automatically runs prune.";
      };

      pruneApproved = mkOption {
        type = types.bool;
        default = false;
        description = "Explicit owner approval for separate manual `data.sh prune`; runtime env is also required.";
      };
    };
  };

  cleanVaultMount = lib.removeSuffix "/" cfg.vaultMount;
  sourcePaths = lib.mapAttrsToList (_: entry: entry.path) cfg.sources;
  usesVault = lib.any (
    path: path == cleanVaultMount || lib.hasPrefix "${cleanVaultMount}/" path
  ) sourcePaths;

  secretsEnabled = config.instaNix.secrets.enable or false;
  secretEntries = if secretsEnabled then config.instaNix.secrets.secrets or { } else { };
  matchingPasswordSecrets = lib.filter (
    entry:
    (entry.purpose or "") == "restic-password"
    && (entry.application or "") == "restic"
    && (entry.required or true)
    && (entry.path or "") == cfg.passwordFile
  ) (lib.attrValues secretEntries);

  repositoryKind =
    if cfg.repository == "" then
      "unconfigured"
    else if (isLocalRepository cfg.repository) then
      "local"
    else
      "remote";
  localRepository =
    if lib.hasPrefix "local:" cfg.repository then
      lib.removePrefix "local:" cfg.repository
    else
      cfg.repository;

  manifest = {
    schema = 1;
    inherit (cfg)
      enable
      passwordFile
      statusPath
      schedule
      randomizedDelaySec
      retryAttempts
      retryDelaySec
      vaultMount
      vaultDevice
      repositoryId
      remoteApproved
      excludes
      useDefaultExcludes
      ;
    inherit repositoryKind;
    persistent = true;
    noOverlap = true;
    productionEnrollmentRequired = true;
    repositoryConfigured = cfg.repository != "";
    local =
      if repositoryKind == "local" then
        {
          inherit localRepository;
          inherit (cfg.local)
            mountPoint
            device
            fsType
            ;
        }
      else
        null;
    sources = lib.mapAttrsToList (name: entry: {
      inherit name;
      inherit (entry)
        path
        required
        description
        consistency
        ;
    }) cfg.sources;
    retention = {
      inherit (cfg.retention)
        daily
        weekly
        monthly
        prune
        pruneApproved
        ;
      keep_last = 1;
    };
  };
in
{
  options.instaNix.backup = {
    enable = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Schedule production backups. Disabled until O03 NAS credentials and
        repository enrollment, O04 retention approval, and C01 secrets
        enrollment are complete. No repository is initialized automatically.
      '';
    };

    package = mkOption {
      type = types.package;
      readOnly = true;
      description = "Packaged insta-nix-data restore/backup CLI.";
    };

    appSnapshotPackage = mkOption {
      type = types.package;
      readOnly = true;
      description = "Packaged C03 insta-nix-app-snapshot application-consistent staging CLI.";
    };

    repository = mkOption {
      type = types.addCheck types.str repositoryValue;
      default = "";
      description = ''
        Restic repository. Local repositories must already exist and be on an
        expected external mount; remote repositories require explicit approval,
        verification, and `repositoryId`. Never embed credentials in this value.
      '';
    };

    repositoryId = mkOption {
      type = types.nullOr (types.strMatching "^[a-f0-9]{64}$");
      default = null;
      description = "Pinned 64-hex-character Restic repository ID; required for remote repositories.";
    };

    remoteApproved = mkOption {
      type = types.bool;
      default = false;
      description = "Owner approval for a verified remote endpoint; never inferred from repository syntax.";
    };

    local = mkOption {
      type = types.submodule {
        options = {
          mountPoint = mkOption {
            type = types.nullOr safeAbsolutePath;
            default = null;
            description = "Expected external mount containing a local repository.";
          };

          device = mkOption {
            type = types.nullOr types.str;
            default = null;
            description = "Expected block device (for example /dev/disk/by-id/...); verified against mount identity.";
          };

          fsType = mkOption {
            type = types.nullOr (types.strMatching "^[a-zA-Z0-9._-]+$");
            default = null;
            description = "Expected external filesystem type; tmpfs/root/Vault destinations are refused at runtime.";
          };
        };
      };
      default = { };
      description = "Local backup mount identity; all fields are required when a local repository is enabled.";
    };

    passwordFile = mkOption {
      type = runtimePath;
      default = "/run/secrets/restic-password";
      description = ''
        Protected Restic password file provisioned by C01. Only its path is
        stored; the value is never read into Nix, argv, the manifest, or logs.
      '';
    };

    statusPath = mkOption {
      type = safeAbsolutePath;
      default = "/var/lib/insta-nix/backup/status.json";
      description = "Atomic schema-1 backup status; contains no credentials.";
    };

    lockPath = mkOption {
      type = safeAbsolutePath;
      default = "/run/insta-nix-backup/backup.lock";
      description = "flock path preventing overlapping backups/checks.";
    };

    cacheDirectory = mkOption {
      type = safeAbsolutePath;
      default = "/var/cache/insta-nix/restic";
      description = "Restic cache directory, outside backup sources and credentials.";
    };

    schedule = mkOption {
      type = types.str;
      default = "daily";
      description = "systemd OnCalendar expression; proposed daily schedule.";
    };

    randomizedDelaySec = mkOption {
      type = types.ints.between 0 21600;
      default = 3600;
      description = "Bounded systemd randomized delay in seconds.";
    };

    retryAttempts = mkOption {
      type = types.ints.between 1 10;
      default = 3;
      description = "Maximum restic attempts for transient failures on a remote backend.";
    };

    retryDelaySec = mkOption {
      type = types.ints.between 0 3600;
      default = 30;
      description = "Delay between bounded backup retries.";
    };

    vaultMount = mkOption {
      type = safeAbsolutePath;
      default = "/mnt/vault";
      description = "Vault mount canonicalized and identity-checked at runtime.";
    };

    vaultDevice = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "Expected Vault block device; required for Vault sources.";
    };

    sources = mkOption {
      type = types.attrsOf source;
      default = { };
      description = ''
        Explicit source allowlist; `$HOME`, Nix store, root, caches, downloads,
        build outputs, and LLM model roots are not implicitly included. Every
        source declares required vs optional behavior.
      '';
    };

    excludes = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Additional Restic exclusion patterns.";
    };

    useDefaultExcludes = mkOption {
      type = types.bool;
      default = true;
      description = "Exclude caches, build outputs, downloads, Nix store, and LLM models unless explicitly requested.";
    };

    applications = mkOption {
      type = types.listOf application;
      default = [ ];
      description = ''
        C03 explicitly selected application inventory. Disabled records do not
        schedule anything; enabled SQLite apps use supported online backup and
        restricted staging, never blind WAL/main-DB copying.
      '';
    };

    applicationsManifestPath = mkOption {
      type = safeAbsolutePath;
      default = "/etc/insta-nix/backup/applications.json";
      description = "Nix-generated non-secret C03 application inventory.";
    };

    retention = mkOption {
      type = retention;
      default = { };
      description = "Approved tier-B retention policy; production pruning is explicit opt-in.";
    };

    checkSchedule = mkOption {
      type = types.str;
      default = "weekly";
      description = "C04 separate full integrity-check OnCalendar.";
    };

    checkRandomizedDelaySec = mkOption {
      type = types.ints.between 0 21600;
      default = 3600;
      description = "Bounded randomized delay for integrity checks.";
    };

    restoreDrillSchedule = mkOption {
      type = types.str;
      default = "quarterly";
      description = "C04 staged restore-drill OnCalendar; no live restore.";
    };

    restoreDrillRandomizedDelaySec = mkOption {
      type = types.ints.between 0 21600;
      default = 3600;
      description = "Bounded randomized delay for restore drills.";
    };

    checkStatusPath = mkOption {
      type = safeAbsolutePath;
      default = "/var/lib/insta-nix/backup/check-status.json";
      description = "Independent integrity-check status; last_success is separate from backup.";
    };

    restoreDrillStatusPath = mkOption {
      type = safeAbsolutePath;
      default = "/var/lib/insta-nix/backup/restore-drill-status.json";
      description = "Independent restore-drill status; no live restore.";
    };

    restoreDrillStagingRoot = mkOption {
      type = safeAbsolutePath;
      default = "/var/lib/insta-nix/restore-drills";
      description = "Owned new staging root; drills restore only into new subdirectories.";
    };

    manifestPath = mkOption {
      type = safeAbsolutePath;
      default = "/etc/insta-nix/backup/manifest.json";
      description = "Nix-generated non-secret policy manifest.";
    };

    manifest = mkOption {
      type = types.attrsOf types.anything;
      readOnly = true;
      default = manifest;
      description = "Machine-readable backup policy without credentials.";
    };
  };

  config = {
    assertions = [
      {
        assertion = !cfg.enable || cfg.repository != "";
        message = "instaNix.backup.enable requires an explicitly enrolled repository; production defaults are disabled.";
      }
      {
        assertion = !cfg.enable || cfg.sources != { };
        message = "instaNix.backup.enable requires a non-empty explicit source allowlist; HOME is not implicitly included.";
      }
      {
        assertion = !cfg.enable || secretsEnabled;
        message = "instaNix.backup.enable requires C01 instaNix.secrets.enable; production remains disabled without owner-approved enrollment.";
      }
      {
        assertion = !cfg.enable || matchingPasswordSecrets != [ ];
        message = ''
          instaNix.backup.enable requires C01 secret
          instaNix.secrets.secrets.restic-password with purpose restic-password,
          application restic, required=true, and path ${cfg.passwordFile}.
        '';
      }
      {
        assertion =
          repositoryKind != "remote" || !cfg.enable || (cfg.remoteApproved && cfg.repositoryId != null);
        message = "remote backup requires remoteApproved=true and a pinned repositoryId.";
      }
      {
        assertion =
          repositoryKind != "local"
          || !cfg.enable
          || (cfg.local.mountPoint != null && cfg.local.device != null && cfg.local.fsType != null);
        message = "local backup requires local.mountPoint, local.device, and local.fsType mount identity.";
      }
      {
        assertion =
          !cfg.enable
          || repositoryKind != "local"
          || (
            localRepository != "/"
            && !(lib.hasPrefix "${cfg.vaultMount}/" localRepository)
            && localRepository != cfg.vaultMount
            && !(lib.hasPrefix "/nix/store/" localRepository)
            && localRepository != "/nix/store"
          );
        message = "local backup repository must not be root, Vault, or the Nix store.";
      }
      {
        assertion = !usesVault || !cfg.enable || cfg.vaultDevice != null;
        message = "Vault sources require a configured vaultDevice for actual mount identity verification.";
      }
      {
        assertion = lib.unique sourcePaths == sourcePaths;
        message = "instaNix.backup.sources contains duplicate paths.";
      }
      {
        assertion = !cfg.enable || cfg.schedule != "";
        message = "instaNix.backup.schedule must not be empty.";
      }
      {
        assertion = lib.hasPrefix "/etc/" cfg.manifestPath;
        message = "instaNix.backup.manifestPath must be below /etc/.";
      }
      {
        assertion = lib.hasPrefix "/etc/" cfg.applicationsManifestPath;
        message = "instaNix.backup.applicationsManifestPath must be below /etc/.";
      }
      {
        assertion =
          lib.unique (map (app: app.name) cfg.applications) == map (app: app.name) cfg.applications;
        message = "instaNix.backup.applications contains duplicate names.";
      }
      {
        assertion = lib.all (
          app: !app.enabled || app.kind != "atomic-note" || app.source != null
        ) cfg.applications;
        message = "Atomic Note requires an explicit source task file.";
      }
      {
        assertion = lib.all (
          app:
          !app.enabled
          || app.kind != "screen-time"
          || (app.database != null && app.home != null && app.stateDirectory != null)
        ) cfg.applications;
        message = "Screen Time requires explicit database, home, and stateDirectory; overrides cannot be guessed.";
      }
      {
        assertion = lib.all (
          app: !app.enabled || (app.kind != "codex-lb" && app.kind != "sqlite") || app.database != null
        ) cfg.applications;
        message = "SQLite applications require an explicit database path.";
      }
      {
        assertion = lib.all (
          app: !app.enabled || app.kind != "flatpak" || app.appId != "" || app.source != null
        ) cfg.applications;
        message = "Flatpak selection requires appId or an explicit safe-export source.";
      }
      {
        assertion = lib.all (
          app: !app.enabled || app.kind != "custom" || (lib.hasPrefix "/" app.command && app.command != "")
        ) cfg.applications;
        message = "Custom application hooks require an absolute executable; shell commands are not accepted.";
      }
      {
        assertion = lib.all (
          app: !app.enabled || app.consistency != "manual-export" || (app.sourceIsExport && app.ownerApproved)
        ) cfg.applications;
        message = "manual-export requires an already-consistent source marked sourceIsExport and ownerApproved.";
      }
    ];
  };
}
