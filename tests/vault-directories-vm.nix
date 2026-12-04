{ pkgs, ... }:
{
  name = "vault-directory-preservation";
  nodes.machine = _: {
    users.users.fixture = {
      isNormalUser = true;
      uid = 1500;
    };
    environment.systemPackages = [ pkgs.util-linux ];
  };
  testScript = ''
    machine.start()
    machine.wait_for_unit("multi-user.target")
    machine.succeed("mkdir -m 0755 /tmp/vault-root", "mkdir -m 0711 /tmp/vault-root/data", "echo sentinel > /tmp/vault-root/data/sentinel")
    machine.succeed("bash ${../modules/system/storage/vault-directories.sh} /tmp/vault-root fixture")
    machine.succeed("test $(stat -c %u:%a /tmp/vault-root/data) = 0:711", "grep -Fx sentinel /tmp/vault-root/data/sentinel")
    machine.succeed("test $(stat -c %u:%a /tmp/vault-root/lmstudio-models) = 1500:750")
    machine.succeed("mkdir -m 0750 /tmp/vault-user", "chown fixture:users /tmp/vault-user")
    machine.succeed("bash ${../modules/system/storage/vault-directories.sh} /tmp/vault-user fixture")
    machine.succeed("test $(stat -c %u:%a /tmp/vault-user/data) = 1500:750")
    machine.succeed("mkdir -m 0755 /tmp/vault-invalid", "ln -s /tmp /tmp/vault-invalid/data")
    machine.fail("bash ${../modules/system/storage/vault-directories.sh} /tmp/vault-invalid fixture")
  '';
}
