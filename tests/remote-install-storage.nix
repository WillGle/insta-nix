{ pkgs, ... }:
let
  vaultUuid = "7931cd56-985d-4dd3-a3aa-4064e26a8d02";
  drive = serial: {
    size = 256;
    driveConfig.deviceExtraOpts.serial = serial;
  };
  node = serials: {
    virtualisation = {
      useBootLoader = true;
      useEFIBoot = true;
      emptyDiskImages = map drive serials;
    };
    boot.loader = {
      systemd-boot.enable = true;
      efi.canTouchEfiVariables = true;
    };
    environment.systemPackages = [ pkgs.e2fsprogs ];
    system.extraDependencies = [
      ../install/preflight.sh
      ../install/inventory.sh
    ];
  };
in
{
  name = "remote-install-storage";
  globalTimeout = 240;

  nodes = {
    systemFirst = node [
      "os-test"
      "vault-test"
    ];
    vaultFirst = node [
      "vault-test"
      "os-test"
    ];
  };

  testScript = ''
    for machine in [systemFirst, vaultFirst]:
        machine.start(allow_reboot=True)
    target = "/dev/disk/by-id/virtio-os-test"
    vault = "/dev/disk/by-id/virtio-vault-test"
    preflight = "INSTA_NIX_INVENTORY_SCRIPT=${../install/inventory.sh} ${pkgs.bash}/bin/bash ${../install/preflight.sh}"
    devices = []

    def reject(machine, command, reason):
        status, output = machine.execute(f"{command} 2>&1")
        assert status == 1 and reason in output, (status, output)

    for machine in [systemFirst, vaultFirst]:
        machine.succeed("test -d /sys/firmware/efi", "udevadm settle")
        devices.append(machine.succeed(f"readlink -f {target}").strip())
        machine.succeed(
            f"mkfs.ext4 -F -U ${vaultUuid} {vault}",
            "mkdir -p /mnt/test-vault",
            f"mount {vault} /mnt/test-vault",
            "printf 'vault sentinel\n' > /mnt/test-vault/sentinel",
        )
        reject(machine, f"{preflight} {target} wrong-serial ${vaultUuid}", "disk serial does not match")
        reject(machine, f"{preflight} {vault} vault-test", "mounted or used as swap")
        machine.succeed("umount /mnt/test-vault")
        reject(machine, f"{preflight} {vault} vault-test ${vaultUuid}", "protected filesystem")
        machine.succeed(f"{preflight} {target} os-test ${vaultUuid}")
        machine.succeed(f"mkswap {target}", f"swapon {target}")
        reject(machine, f"{preflight} {target} os-test ${vaultUuid}", "mounted or used as swap")
        machine.succeed(f"swapoff {target}")
        machine.reboot()
        machine.succeed(
            "udevadm settle",
            f"mount {vault} /mnt/test-vault",
            "grep -Fx 'vault sentinel' /mnt/test-vault/sentinel",
        )

    assert devices[0] != devices[1], devices
  '';
}
