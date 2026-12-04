{
  lib,
  pkgs,
  modulePath ? ../modules/system/backup,
}:
let
  # Keep this test independent of sops evaluation while checking the exact
  # C01 contract that the real workstation/recovery modules provide.
  secretsStub = { lib, ... }: {
    options.instaNix.secrets = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
      };
      secrets = lib.mkOption {
        type = lib.types.attrsOf lib.types.anything;
        default = { };
      };
    };
  };

  base = {
    system.stateVersion = "26.05";
    boot.loader.grub.enable = false;
    fileSystems."/" = {
      device = "/dev/vda1";
      fsType = "ext4";
    };
  };

  setup =
    extra:
    lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        modulePath
        secretsStub
        base
        extra
      ];
    };

  disabled = setup { };
  recovery = setup {
    instaNix.backup.enable = false;
  };

  enabled = setup {
    instaNix.secrets = {
      enable = true;
      secrets.restic-password = {
        purpose = "restic-password";
        application = "restic";
        required = true;
        path = "/run/secrets/restic-password";
      };
    };

    instaNix.backup = {
      enable = true;
      repository = "/mnt/backup/restic";
      repositoryId = null;
      local = {
        mountPoint = "/mnt/backup";
        device = "/dev/disk/by-id/synthetic-backup";
        fsType = "ext4";
      };
      passwordFile = "/run/secrets/restic-password";
      schedule = "daily";
      randomizedDelaySec = 3600;
      retryAttempts = 3;
      retryDelaySec = 30;
      sources = {
        documents = {
          path = "/home/will/Documents";
          required = true;
        };
        wallpapers = {
          path = "/home/will/Pictures/Wallpapers";
          required = false;
        };
      };
    };
  };

  remoteEnabled = setup {
    instaNix.secrets = {
      enable = true;
      secrets.restic-password = {
        purpose = "restic-password";
        application = "restic";
        required = true;
        path = "/run/secrets/restic-password";
      };
    };
    instaNix.backup = {
      enable = true;
      repository = "rest:https://backup.invalid/repo";
      repositoryId = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
      remoteApproved = true;
      passwordFile = "/run/secrets/restic-password";
      sources.rootless = {
        path = "/home/will/Documents";
        required = true;
      };
    };
  };

  service = enabled.config.systemd.services.insta-nix-backup;
  timer = enabled.config.systemd.timers.insta-nix-backup;
  productionManifest = enabled.config.instaNix.backup.manifest;
  package = disabled.config.instaNix.backup.package;

  policyFile = pkgs.writeText "check-backup-policy.json" (
    builtins.toJSON {
      service = {
        inherit (service) requires;
        inherit (service) serviceConfig;
      };
      timer = {
        inherit (timer) timerConfig;
      };
      manifest = productionManifest;
    }
  );
  remotePolicyFile = pkgs.writeText "check-backup-remote.json" (
    builtins.toJSON remoteEnabled.config.systemd.services.insta-nix-backup.serviceConfig
  );

  noFailedAssertions = config: lib.all (entry: entry.assertion) config.assertions;
in
assert lib.assertMsg (
  !disabled.config.systemd.services ? insta-nix-backup
) "backup service must not exist when disabled";
assert lib.assertMsg (
  !disabled.config.systemd.timers ? insta-nix-backup
) "backup timer must not exist when disabled";
assert lib.assertMsg (!disabled.config.instaNix.backup.enable) "backup must default to disabled";
assert lib.assertMsg (noFailedAssertions disabled.config)
  "disabled backup must have no failed assertions";
assert lib.assertMsg (noFailedAssertions recovery.config)
  "recovery must not require production backup enrollment";
assert lib.assertMsg (noFailedAssertions enabled.config)
  "fully enrolled synthetic backup must evaluate";
assert lib.assertMsg (noFailedAssertions remoteEnabled.config)
  "verified remote backup must evaluate";
assert lib.assertMsg (lib.any (candidate: candidate == package)
  recovery.config.environment.systemPackages
) "recovery must include the insta-nix-data restore/backup CLI";
assert lib.assertMsg (service.serviceConfig.Type == "oneshot") "backup must be oneshot";
assert lib.assertMsg (
  service.serviceConfig.Restart == "no"
) "backup retry must remain bounded inside data.sh";
assert lib.assertMsg (service.serviceConfig.Nice == 19) "backup must use low CPU priority";
assert lib.assertMsg (
  service.serviceConfig.IOSchedulingClass == "idle"
) "backup must use idle I/O scheduling";
assert lib.assertMsg (lib.elem "sops-install-secrets.service" service.requires)
  "backup must require C01 secret provisioning";
assert lib.assertMsg (timer.timerConfig.Persistent or false
) "missed-run persistence must be enabled";
assert lib.assertMsg (timer.timerConfig.FixedRandomDelay or false
) "randomized delay must be bounded";
assert lib.assertMsg (
  timer.timerConfig.RandomizedDelaySec == "3600s"
) "randomized delay must be explicitly bounded";
assert lib.assertMsg (
  timer.timerConfig.OnCalendar == "daily"
) "daily proposed schedule must be preserved";
assert lib.assertMsg (
  enabled.config.systemd.timers.insta-nix-restore-drill.timerConfig.OnCalendar == "quarterly"
) "restore drill must follow the approved quarterly policy";
assert lib.assertMsg (lib.hasInfix "--optional-source" service.serviceConfig.ExecStart)
  "optional sources must be passed separately";
assert lib.assertMsg (
  !(lib.hasInfix "restic init" service.serviceConfig.ExecStart)
) "no automatic repository initialization";
assert lib.assertMsg (productionManifest.schema == 1) "backup manifest schema";
assert lib.assertMsg (productionManifest.retention.daily == 7) "O04 tier-B daily retention";
assert lib.assertMsg (productionManifest.retention.weekly == 4) "O04 tier-B weekly retention";
assert lib.assertMsg (productionManifest.retention.monthly == 1) "O04 tier-B monthly retention";
assert lib.assertMsg (!productionManifest.retention.prune) "C02 must not enable production pruning";
assert lib.assertMsg (
  productionManifest.local.fsType == "ext4"
) "local expected filesystem identity";
assert lib.assertMsg (lib.any (
  source: source.name == "wallpapers" && !source.required
) productionManifest.sources) "optional sources must be represented";
pkgs.runCommand "check-backup" { } ''
  set -euo pipefail
  ${pkgs.jq}/bin/jq -e '
    .service.serviceConfig.Type == "oneshot"
    and .timer.timerConfig.Persistent == true
    and .timer.timerConfig.FixedRandomDelay == true
    and (.service.serviceConfig.Environment | any(startswith("RESTIC_PASSWORD_FILE=")))
    and ((.service.serviceConfig.Environment | map(ascii_downcase) | join(" ")) | contains("restic-password=") | not)
    and (.manifest | has("repository") | not)
    and (.manifest | tostring | contains("restic-password=") | not)
    and .manifest.retention.daily == 7
    and .manifest.retention.weekly == 4
    and .manifest.retention.monthly == 1
  ' ${policyFile} >/dev/null
  ${pkgs.jq}/bin/jq -e '
    ((.Environment | map(ascii_downcase) | join(" ")) | contains("restic-password=") | not)
    and ([.Environment[] | select(startswith("INSTA_NIX_BACKUP_REMOTE_APPROVED="))] == ["INSTA_NIX_BACKUP_REMOTE_APPROVED=true"])
    and ([.Environment[] | select(startswith("INSTA_NIX_BACKUP_REPOSITORY_ID="))] == ["INSTA_NIX_BACKUP_REPOSITORY_ID=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"])
    and (.ExecStart | contains("restic init") | not)
  ' ${remotePolicyFile} >/dev/null
  touch $out
''
