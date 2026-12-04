{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.instaNix.firstBoot;
  transitionArgs =
    lib.optionalString (cfg.transitionConfig != null && cfg.transitionSha256 != null)
      " --transition-config ${lib.escapeShellArg cfg.transitionConfig} --transition-sha256 ${lib.escapeShellArg cfg.transitionSha256}";
  bundle = pkgs.runCommand "insta-nix-first-boot-base" { } ''
    mkdir -p "$out/lib/insta-nix-first-boot/install" "$out/lib/insta-nix-first-boot/scripts" "$out/bin"
    cp ${../../install/first_boot_base.py} "$out/lib/insta-nix-first-boot/install/first_boot_base.py"
    cp ${../../install/first_boot_transition.py} "$out/lib/insta-nix-first-boot/install/first_boot_transition.py"
    cp ${../../install/first_boot_acceptance.py} "$out/lib/insta-nix-first-boot/install/first_boot_acceptance.py"
    cp ${../../install/first_boot_acceptance_cli.py} "$out/lib/insta-nix-first-boot/install/first_boot_acceptance_cli.py"
    cp ${../../install/first_boot_deployment.py} "$out/lib/insta-nix-first-boot/install/first_boot_deployment.py"
    cp ${../../install/first_boot_reconcile.py} "$out/lib/insta-nix-first-boot/install/first_boot_reconcile.py"
    cp ${../../install/first_boot_reconcile_worker.py} "$out/lib/insta-nix-first-boot/install/first_boot_reconcile_worker.py"
    cp ${../../install/first_boot_secrets.py} "$out/lib/insta-nix-first-boot/install/first_boot_secrets.py"
    cp ${../../install/first_boot_vault.py} "$out/lib/insta-nix-first-boot/install/first_boot_vault.py"
    cp ${../../install/first_boot_restore.py} "$out/lib/insta-nix-first-boot/install/first_boot_restore.py"
    cp ${../../install/first_boot_restore_plan.py} "$out/lib/insta-nix-first-boot/install/first_boot_restore_plan.py"
    cp ${../../install/first_boot_restore_copy.py} "$out/lib/insta-nix-first-boot/install/first_boot_restore_copy.py"
    cp ${../../install/first_boot_restore_apply.py} "$out/lib/insta-nix-first-boot/install/first_boot_restore_apply.py"
    cp ${../../install/first_boot_integrity.py} "$out/lib/insta-nix-first-boot/install/first_boot_integrity.py"
    cp ${../../install/first_boot_restore_stage.py} "$out/lib/insta-nix-first-boot/install/first_boot_restore_stage.py"
    cp ${../../install/first_boot_stage_workflow.py} "$out/lib/insta-nix-first-boot/install/first_boot_stage_workflow.py"
    cp ${../../install/first_boot_stage.py} "$out/lib/insta-nix-first-boot/install/first_boot_stage.py"
    cp ${../../install/inventory.sh} "$out/lib/insta-nix-first-boot/install/inventory.sh"
    cp ${../../install/first_boot_state.py} "$out/lib/insta-nix-first-boot/install/first_boot_state.py"
    cp ${../../install/first_boot_version.py} "$out/lib/insta-nix-first-boot/install/first_boot_version.py"
    cp ${../../install/first_boot_status.py} "$out/lib/insta-nix-first-boot/install/first_boot_status.py"
    cp ${../../install/first_boot_step.py} "$out/lib/insta-nix-first-boot/install/first_boot_step.py"
    cp ${../../scripts/doctor.sh} "$out/lib/insta-nix-first-boot/scripts/doctor.sh"
    cp ${../../scripts/verify-release.sh} "$out/lib/insta-nix-first-boot/scripts/verify-release.sh"
    cat > "$out/bin/insta-nix-first-boot-base" <<EOF
    #!${pkgs.runtimeShell}
    exec ${pkgs.python3}/bin/python3 "$out/lib/insta-nix-first-boot/install/first_boot_base.py" "\$@"
    EOF
    chmod +x "$out/bin/insta-nix-first-boot-base"
    cat > "$out/bin/insta-nix-first-boot-acceptance" <<EOF
    #!${pkgs.runtimeShell}
    exec ${pkgs.python3}/bin/python3 "$out/lib/insta-nix-first-boot/install/first_boot_acceptance_cli.py" "\$@"
    EOF
    chmod +x "$out/bin/insta-nix-first-boot-acceptance"
    cat > "$out/bin/insta-nix-first-boot-deployment" <<EOF
    #!${pkgs.runtimeShell}
    exec ${pkgs.python3}/bin/python3 "$out/lib/insta-nix-first-boot/install/first_boot_deployment.py" "\$@"
    EOF
    chmod +x "$out/bin/insta-nix-first-boot-deployment"
    cat > "$out/bin/insta-nix-first-boot-reconcile-system" <<EOF
    #!${pkgs.runtimeShell}
    exec ${pkgs.python3}/bin/python3 "$out/lib/insta-nix-first-boot/install/first_boot_reconcile.py" "\$@"
    EOF
    chmod +x "$out/bin/insta-nix-first-boot-reconcile-system"
    ln -s insta-nix-first-boot-reconcile-system "$out/bin/insta-nix-first-boot-reconcile"
    cat > "$out/bin/insta-nix-first-boot-secrets" <<EOF
    #!${pkgs.runtimeShell}
    exec ${pkgs.python3}/bin/python3 "$out/lib/insta-nix-first-boot/install/first_boot_secrets.py" "\$@"
    EOF
    chmod +x "$out/bin/insta-nix-first-boot-secrets"
    cat > "$out/bin/insta-nix-first-boot-vault" <<EOF
    #!${pkgs.runtimeShell}
    exec ${pkgs.python3}/bin/python3 "$out/lib/insta-nix-first-boot/install/first_boot_vault.py" "\$@"
    EOF
    chmod +x "$out/bin/insta-nix-first-boot-vault"
    cat > "$out/bin/insta-nix-first-boot-status" <<EOF
    #!${pkgs.runtimeShell}
    exec ${pkgs.python3}/bin/python3 "$out/lib/insta-nix-first-boot/install/first_boot_status.py" "\$@"
    EOF
    chmod +x "$out/bin/insta-nix-first-boot-status"
    cat > "$out/bin/insta-nix-first-boot-stage" <<EOF
    #!${pkgs.runtimeShell}
    exec ${pkgs.python3}/bin/python3 "$out/lib/insta-nix-first-boot/install/first_boot_stage.py" "\$@"
    EOF
    chmod +x "$out/bin/insta-nix-first-boot-stage"
    cat > "$out/bin/insta-nix-first-boot-restore-plan" <<EOF
    #!${pkgs.runtimeShell}
    exec ${pkgs.python3}/bin/python3 "$out/lib/insta-nix-first-boot/install/first_boot_restore_plan.py" "\$@"
    EOF
    chmod +x "$out/bin/insta-nix-first-boot-restore-plan"
    cat > "$out/bin/insta-nix-first-boot-restore-apply" <<EOF
    #!${pkgs.runtimeShell}
    exec ${pkgs.python3}/bin/python3 "$out/lib/insta-nix-first-boot/install/first_boot_restore_apply.py" "\$@"
    EOF
    chmod +x "$out/bin/insta-nix-first-boot-restore-apply"
  '';
in
{
  options.instaNix.firstBoot = {
    enable = lib.mkEnableOption "the first-boot base health check";
    expectedBaseSystem = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Explicit approved NixOS base closure; never inferred from mutable state.";
    };
    transitionConfig = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Absolute path to the explicitly approved signed-release transition configuration.";
    };
    transitionSha256 = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Independently approved SHA-256 of the transition configuration.";
    };
    verifySecrets = lib.mkEnableOption "verification of an explicitly enrolled C01 secrets manifest";
    secretsManifest = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Absolute path to the non-secret C01 metadata manifest.";
    };
    secretsChecker = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      default = null;
      description = "The enrolled C01 secret-check package.";
    };
    verifyVault = lib.mkEnableOption "verification of the explicitly approved boot and Vault inventory";
    inventoryPath = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Absolute path to the approved inventory sidecar.";
    };
    inventorySha256 = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Independently approved inventory sidecar SHA-256.";
    };
    diskById = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Approved boot disk whole-device by-id path.";
    };
    diskSerial = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Approved boot disk serial.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion =
          cfg.expectedBaseSystem != null
          &&
            builtins.match "/nix/store/[a-z0-9]{32}-nixos-system-[^/[:space:]]+" cfg.expectedBaseSystem != null;
        message = "first boot requires an explicit approved NixOS base closure";
      }
      {
        assertion =
          (cfg.transitionConfig == null && cfg.transitionSha256 == null)
          || (
            cfg.transitionConfig != null
            && lib.hasPrefix "/" cfg.transitionConfig
            && cfg.transitionSha256 != null
            && builtins.match "[0-9a-f]{64}" cfg.transitionSha256 != null
          );
        message = "first boot transition requires an absolute configuration and approved SHA-256";
      }
      {
        assertion =
          !cfg.verifySecrets
          || (
            cfg.secretsManifest != null && lib.hasPrefix "/" cfg.secretsManifest && cfg.secretsChecker != null
          );
        message = "first-boot secrets verification requires an explicit manifest and C01 checker";
      }
      {
        assertion =
          !cfg.verifyVault
          || (
            cfg.inventoryPath != null
            && lib.hasPrefix "/" cfg.inventoryPath
            && cfg.inventorySha256 != null
            && builtins.match "[0-9a-f]{64}" cfg.inventorySha256 != null
            && cfg.diskById != null
            && builtins.match "/dev/disk/by-id/[A-Za-z0-9._:+-]+" cfg.diskById != null
            && cfg.diskSerial != null
            && cfg.diskSerial != ""
          );
        message = "first-boot Vault verification requires approved inventory, digest and disk identity";
      }
    ];
    environment.systemPackages = [ bundle ];
    systemd = {
      services = {
        insta-nix-first-boot-base = {
          description = "Verify the approved first-boot base";
          after = [
            "network-online.target"
            "sshd.service"
          ];
          wants = [ "network-online.target" ];
          serviceConfig = {
            Type = "oneshot";
            StateDirectory = "insta-nix-first-boot";
            StateDirectoryMode = "0700";
            UMask = "0077";
            TimeoutStartSec = "35min";
            ExecStart = "${bundle}/bin/insta-nix-first-boot-base --state-dir /var/lib/insta-nix-first-boot --expected-system ${
              lib.escapeShellArg (if cfg.expectedBaseSystem == null then "" else cfg.expectedBaseSystem)
            }${transitionArgs}";
            Restart = "no";
          };
        };
        insta-nix-first-boot-secrets = lib.mkIf cfg.verifySecrets {
          description = "Verify enrolled first-boot secret metadata";
          after = [
            "insta-nix-first-boot-base.service"
            "sops-install-secrets.service"
          ];
          requires = [ "insta-nix-first-boot-base.service" ];
          serviceConfig = {
            Type = "oneshot";
            StateDirectory = "insta-nix-first-boot";
            StateDirectoryMode = "0700";
            UMask = "0077";
            TimeoutStartSec = "35min";
            ExecStart = "${bundle}/bin/insta-nix-first-boot-secrets --state-dir /var/lib/insta-nix-first-boot --expected-system ${
              lib.escapeShellArg (if cfg.expectedBaseSystem == null then "" else cfg.expectedBaseSystem)
            } --manifest ${
              lib.escapeShellArg (if cfg.secretsManifest == null then "" else cfg.secretsManifest)
            } --checker ${
              lib.escapeShellArg (
                if cfg.secretsChecker == null then "" else "${cfg.secretsChecker}/bin/secret-check"
              )
            }${transitionArgs}";
            Restart = "no";
          };
        };
        insta-nix-first-boot-vault = lib.mkIf cfg.verifyVault {
          description = "Verify approved first-boot Vault and boot disk identity";
          after = [
            "insta-nix-first-boot-base.service"
            "mnt-vault.mount"
          ]
          ++ lib.optional cfg.verifySecrets "insta-nix-first-boot-secrets.service";
          requires = [ "insta-nix-first-boot-base.service" ];
          serviceConfig = {
            Type = "oneshot";
            StateDirectory = "insta-nix-first-boot";
            StateDirectoryMode = "0700";
            UMask = "0077";
            TimeoutStartSec = "35min";
            ExecStart = "${bundle}/bin/insta-nix-first-boot-vault --state-dir /var/lib/insta-nix-first-boot --expected-system ${
              lib.escapeShellArg (if cfg.expectedBaseSystem == null then "" else cfg.expectedBaseSystem)
            } --inventory ${
              lib.escapeShellArg (if cfg.inventoryPath == null then "" else cfg.inventoryPath)
            } --inventory-sha256 ${
              lib.escapeShellArg (if cfg.inventorySha256 == null then "" else cfg.inventorySha256)
            } --disk-by-id ${
              lib.escapeShellArg (if cfg.diskById == null then "" else cfg.diskById)
            } --disk-serial ${
              lib.escapeShellArg (if cfg.diskSerial == null then "" else cfg.diskSerial)
            }${transitionArgs}";
            Restart = "no";
          };
        };
      };
      # Timers launch the checks independently of multi-user.target, so slow
      # signature verification or unavailable enrollment cannot hold boot.
      # Failed checks retry without an unbounded restart loop.
      timers = {
        insta-nix-first-boot-base = {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnBootSec = "10min";
            OnUnitInactiveSec = "1h";
            AccuracySec = "1min";
          };
        };
        insta-nix-first-boot-secrets = lib.mkIf cfg.verifySecrets {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnBootSec = "12min";
            OnUnitInactiveSec = "1h";
            AccuracySec = "1min";
          };
        };
        insta-nix-first-boot-vault = lib.mkIf cfg.verifyVault {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnBootSec = "14min";
            OnUnitInactiveSec = "1h";
            AccuracySec = "1min";
          };
        };
      };
    };
  };
}
