{ pkgs, ... }:
let
  activation = pkgs.writeShellScript "activation-fixture" ''
    ${pkgs.coreutils}/bin/sleep 600 &
    echo "$!" > /run/activation-fixture-child
    wait
  '';
  quiesce = pkgs.writeText "deployment-quiesce.py" (
    builtins.readFile ../install/deployment_quiesce.py
  );
  probe = pkgs.writeScript "quiesce-probe" ''
    #!${pkgs.python3}/bin/python3
    import importlib.util
    spec = importlib.util.spec_from_file_location("quiesce", "${quiesce}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    assert module.quiesce()
  '';
in
{
  name = "deployment-watchdog-quiesce";
  nodes.machine = _: {
    systemd.services.insta-nix-deployment-activation = {
      description = "Synthetic long-running activation";
      serviceConfig = {
        Type = "simple";
        ExecStart = activation;
        KillMode = "control-group";
      };
    };
  };
  testScript = ''
    machine.start(allow_reboot=True)
    machine.wait_for_unit("multi-user.target")
    for attempt in range(2):
        machine.succeed("systemctl start insta-nix-deployment-activation.service")
        machine.wait_for_file("/run/activation-fixture-child")
        machine.succeed("kill -0 $(cat /run/activation-fixture-child)")
        machine.succeed("${probe}")
        machine.succeed("test $(systemctl show insta-nix-deployment-activation.service --property=ActiveState --value) = inactive")
        machine.succeed("! kill -0 $(cat /run/activation-fixture-child) 2>/dev/null")
        machine.succeed("rm /run/activation-fixture-child")
        if attempt == 0:
            machine.reboot()
            machine.wait_for_unit("multi-user.target")
  '';
}
