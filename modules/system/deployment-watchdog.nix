{
  config,
  lib,
  pkgs,
  ...
}:
let
  files = [
    "deployment_activation.py"
    "deployment_activation_worker.py"
    "deployment_cli.py"
    "deployment_controller.py"
    "deployment_plan.py"
    "deployment_prepare.py"
    "deployment_contract.py"
    "deployment_checks.py"
    "deployment_health.py"
    "deployment_rollback.py"
    "deployment_quiesce.py"
    "deployment_state.py"
    "deployment_watchdog.py"
    "deployment_watchdog_runner.py"
    "first_boot_base.py"
    "first_boot_deployment.py"
    "first_boot_secrets.py"
    "first_boot_state.py"
    "first_boot_step.py"
    "first_boot_vault.py"
    "first_boot_version.py"
    "orchestration_checks.py"
    "orchestration_remote.py"
    "orchestration_state.py"
    "inventory.sh"
  ];
  bundle = pkgs.runCommand "insta-nix-deployment-watchdog" { } ''
    mkdir -p "$out/install" "$out/bin" "$out/scripts"
    cp ${../../scripts/verify-release.sh} "$out/scripts/verify-release.sh"
    ${lib.concatMapStringsSep "\n" (
      file: ''cp ${../../install + "/${file}"} "$out/install/${file}"''
    ) files}
    cat > "$out/bin/insta-nix-deployment-watchdog" <<EOF_RUNNER
    #!${pkgs.runtimeShell}
    exec ${pkgs.python3}/bin/python3 "$out/install/deployment_watchdog_runner.py"
    EOF_RUNNER
    chmod +x "$out/bin/insta-nix-deployment-watchdog"
    cat > "$out/bin/insta-nix-deployment-activation" <<EOF_ACTIVATION
    #!${pkgs.runtimeShell}
    exec ${pkgs.python3}/bin/python3 "$out/install/deployment_activation_worker.py"
    EOF_ACTIVATION
    chmod +x "$out/bin/insta-nix-deployment-activation"
    cat > "$out/bin/insta-nix-deployment" <<EOF_CLI
    #!${pkgs.runtimeShell}
    exec ${pkgs.python3}/bin/python3 "$out/install/deployment_cli.py" "\$@"
    EOF_CLI
    chmod +x "$out/bin/insta-nix-deployment"
    PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="$out/install" \
      ${pkgs.python3}/bin/python3 -c 'import deployment_watchdog_runner, deployment_activation_worker, deployment_cli'
  '';
in
{
  options.instaNix.deploymentWatchdog.enable = lib.mkEnableOption "experimental deployment rollback watchdog";

  config = lib.mkIf config.instaNix.deploymentWatchdog.enable {
    environment.systemPackages = [ bundle ];
    systemd = {
      services.insta-nix-deployment-activation = {
        description = "Activate an explicitly authorized deployment";
        path = with pkgs; [
          bash
          coreutils
          gnugrep
          gnused
          gawk
          iproute2
          jq
          nix
          systemd
          util-linux
        ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${bundle}/bin/insta-nix-deployment-activation";
          TimeoutStartSec = "1h";
          KillMode = "control-group";
          NoNewPrivileges = true;
        };
      };
      services.insta-nix-deployment-watchdog = {
        description = "Inspect and recover an authorized deployment";
        path = with pkgs; [
          bash
          coreutils
          gnugrep
          gnused
          gawk
          iproute2
          jq
          nix
          systemd
          util-linux
        ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${bundle}/bin/insta-nix-deployment-watchdog";
          TimeoutStartSec = "1h";
          NoNewPrivileges = true;
        };
      };
      timers.insta-nix-deployment-watchdog = {
        description = "Recheck deployment watchdog deadlines";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "30s";
          OnUnitActiveSec = "30s";
          AccuracySec = "1s";
        };
      };
    };
  };
}
