{ pkgs, lib, ... }:
let
  keys = import (pkgs.path + "/nixos/tests/ssh-keys.nix") pkgs;
  fixturePython = pkgs.writeText "e02-vm-fixture.py" ''
    import hashlib
    import json
    import os
    import pathlib
    import sys
    import time
    from unittest import mock
    sys.path.insert(0, "${../install}")
    import deployment_activation_worker as worker
    import deployment_contract as contract
    import deployment_prepare as prepare
    import deployment_state as journal
    import deployment_watchdog_runner as runner

    directory = runner.DIRECTORY
    if sys.argv[1] == "prepare":
        os.makedirs(directory, mode=0o700)
        known = os.path.realpath("/run/current-system")
        candidate = os.path.realpath("/run/current-system/specialisation/" + sys.argv[2])
        identity = {"osWholeDiskById": "/dev/disk/by-id/fixture", "osSerial": "fixture"}
        host = json.dumps(identity).encode()
        inventory = json.dumps({"identity": identity}).encode()
        value = {"schema": 1, "revision": "a" * 40, "tag": "release-stable-fixture",
                 "manifestSha256": "b" * 64, "inventorySha256": hashlib.sha256(inventory).hexdigest(),
                 "trustAnchorSha256": "c" * 64, "system": candidate, "knownGood": known,
                 "hostIdentitySha256": hashlib.sha256(host).hexdigest(), "backupRepositoryId": "d" * 64,
                 "backupMaxAgeSeconds": 3600, "minimumFreeBytes": 1, "recoveryPlanSha256": "e" * 64,
                 "watchdogSeconds": int(sys.argv[3]) if len(sys.argv) > 3 else 3600,
                 "healthPolicy": {"criticalUnits": ["fixture-critical.service"], "requireDefaultRoute": False}}
        now = int(time.time())
        prepare.prepare(directory, value, inventory, host, contract.digest(value), now,
                        preflight=lambda: True, watchdog_ready=lambda: True, clock=lambda: int(time.time()))
        pathlib.Path("/var/lib/e02-known").write_text(known)
    elif sys.argv[1] == "expire":
        # Set up an already interrupted activation; the timer must recover it.
        value = json.loads(pathlib.Path(directory, "contract.json").read_text())
        path = pathlib.Path(directory, "deployment.json")
        path.unlink()
        deadline = int(time.time()) + 10
        for phase in ("prepared", "armed", "activating"):
            journal.advance(directory, "f" * 32, contract.digest(value), phase, deadline)
    elif sys.argv[1] == "worker":
        with mock.patch.object(worker.vault, "verify", return_value=True), \
             mock.patch.object(worker.rollback.checks, "gc_root_protects", return_value=True), \
             mock.patch.object(worker.rollback.checks, "boot_entry_present", return_value=True):
            sys.exit(worker.main())
    elif sys.argv[1] == "watchdog":
        with mock.patch.object(runner.vault, "verify", return_value=True), \
             mock.patch.object(runner.rollback.checks, "gc_root_protects", return_value=True), \
             mock.patch.object(runner.rollback.checks, "boot_entry_present", return_value=True):
            sys.exit(runner.main())
    else:
        raise SystemExit(2)
  '';
  fixture =
    arg:
    pkgs.writeShellScript "e02-${arg}" ''
      exec ${pkgs.python3}/bin/python3 ${fixturePython} ${arg} "$@"
    '';
in
{
  name = "deployment-rollback-fixture";
  nodes.machine = { ... }: {
    imports = [ ../modules/system/deployment-watchdog.nix ];
    instaNix.deploymentWatchdog.enable = true;
    services.openssh = {
      enable = true;
      ports = [ 2222 ];
      hostKeys = [
        {
          path = "/etc/fixture-host-key";
          type = "ed25519";
        }
      ];
      settings.PermitRootLogin = "prohibit-password";
    };
    users.users.root.openssh.authorizedKeys.keys = [ keys.snakeOilEd25519PublicKey ];
    environment.etc = {
      "fixture-host-key" = {
        source = keys.snakeOilEd25519PrivateKey;
        mode = "0600";
      };
      "fixture-ssh-key" = {
        source = keys.snakeOilEd25519PrivateKey;
        mode = "0600";
      };
      "fixture-known-hosts".text = "[127.0.0.1]:2222 ${keys.snakeOilEd25519PublicKey}\n";
    };
    boot.loader = {
      grub.enable = lib.mkForce false;
      external = {
        enable = true;
        installHook = "${pkgs.coreutils}/bin/true";
      };
    };
    systemd.services = {
      fixture-critical = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${pkgs.coreutils}/bin/true";
        };
      };
      insta-nix-deployment-activation.serviceConfig.ExecStart = lib.mkForce (fixture "worker");
      insta-nix-deployment-watchdog.serviceConfig.ExecStart = lib.mkForce (fixture "watchdog");
    };
    specialisation = {
      healthy.configuration = {
        environment.etc."e02-healthy".text = "fixture";
      };
      broken.configuration = {
        systemd.services.fixture-critical.enable = lib.mkForce false;
      };
    };
  };
  testScript = ''
    machine.start(allow_reboot=True)
    machine.wait_for_unit("multi-user.target")
    machine.wait_for_unit("fixture-critical.service")
    machine.wait_for_unit("insta-nix-deployment-watchdog.timer")
    machine.succeed("echo unchanged > /var/lib/e02-user-data", "${fixture "prepare"} broken")
    machine.fail("systemctl start insta-nix-deployment-activation.service")
    machine.succeed("grep -q 'rolling-back' /var/lib/insta-nix/deployment/deployment.json")
    machine.succeed("systemctl start insta-nix-deployment-watchdog.service")
    machine.succeed("grep -q 'rolled-back' /var/lib/insta-nix/deployment/deployment.json")
    machine.succeed("test $(readlink -f /run/current-system) = $(cat /var/lib/e02-known)")
    machine.succeed("test $(cat /var/lib/e02-user-data) = unchanged")
    machine.reboot()
    machine.wait_for_unit("multi-user.target")
    machine.succeed("test $(cat /var/lib/e02-user-data) = unchanged")
    machine.succeed("grep -q 'rolled-back' /var/lib/insta-nix/deployment/deployment.json")
    machine.succeed("mv /var/lib/insta-nix/deployment /var/lib/insta-nix/previous-fixture", "${fixture "prepare"} healthy")
    machine.succeed("systemctl start insta-nix-deployment-activation.service")
    machine.succeed("grep -q 'health-check' /var/lib/insta-nix/deployment/deployment.json")
    machine.wait_for_unit("sshd.service")
    machine.succeed("install -m 0600 /etc/fixture-ssh-key /run/fixture-ssh-key")
    machine.succeed("approval=$(${pkgs.jq}/bin/jq -r .contractSha256 /var/lib/insta-nix/deployment/deployment.json); operation=$(${pkgs.jq}/bin/jq -r .operation /var/lib/insta-nix/deployment/deployment.json); timeout 30s ssh -n -i /run/fixture-ssh-key -o StrictHostKeyChecking=yes -o UserKnownHostsFile=/etc/fixture-known-hosts -o BatchMode=yes -p 2222 root@127.0.0.1 insta-nix-deployment --confirm --state-dir /var/lib/insta-nix/deployment --contract /var/lib/insta-nix/deployment/contract.json --approval $approval --operation $operation")
    machine.succeed("grep -q 'committed' /var/lib/insta-nix/deployment/deployment.json")
    machine.succeed("approval=$(${pkgs.jq}/bin/jq -r .contractSha256 /var/lib/insta-nix/deployment/deployment.json); insta-nix-deployment --rollback --state-dir /var/lib/insta-nix/deployment --contract /var/lib/insta-nix/deployment/contract.json --approval $approval")
    machine.wait_until_succeeds("grep -q 'rolled-back' /var/lib/insta-nix/deployment/deployment.json", timeout=300)
    machine.succeed("test $(readlink -f /run/current-system) = $(cat /var/lib/e02-known)", "test $(cat /var/lib/e02-user-data) = unchanged")
    machine.succeed("mv /var/lib/insta-nix/deployment /var/lib/insta-nix/expired-fixture", "${fixture "prepare"} healthy 300")
    # A healthy activation in this disposable VM takes about 152 s because the
    # worker verifies both complete closures. The watchdog must remain longer
    # than a legitimate activation; the separate 10 s `expire` case below keeps
    # short-deadline recovery covered.
    # The SSH client disconnects while the independently managed activation
    # continues. Without a reconnect confirmation the watchdog must roll back.
    machine.fail("timeout 3s ssh -n -i /run/fixture-ssh-key -o StrictHostKeyChecking=yes -o UserKnownHostsFile=/etc/fixture-known-hosts -o BatchMode=yes -p 2222 root@127.0.0.1 'systemctl start --no-block insta-nix-deployment-activation.service; exec sleep 300'")
    machine.wait_until_succeeds("grep -q 'health-check' /var/lib/insta-nix/deployment/deployment.json", timeout=240)
    machine.wait_until_succeeds("grep -q 'rolled-back' /var/lib/insta-nix/deployment/deployment.json", timeout=300)
    machine.succeed("test $(readlink -f /run/current-system) = $(cat /var/lib/e02-known)", "test $(cat /var/lib/e02-user-data) = unchanged")
    machine.succeed("mv /var/lib/insta-nix/deployment /var/lib/insta-nix/confirmed-fixture", "${fixture "prepare"} healthy", "${fixture "expire"}")
    machine.wait_until_succeeds("grep -q 'rolled-back' /var/lib/insta-nix/deployment/deployment.json", timeout=300)
    machine.succeed("test $(readlink -f /run/current-system) = $(cat /var/lib/e02-known)", "test $(cat /var/lib/e02-user-data) = unchanged")
  '';
}
