{ pkgs, home-manager, ... }:
{
  name = "insta-nix-health-monitor";
  nodes.machine = { lib, ... }: {
    imports = [
      home-manager.nixosModules.home-manager
      ../modules/system/maintenance/default.nix
    ];
    options.primaryUser.username = lib.mkOption { type = lib.types.str; };
    config = {
      primaryUser.username = "fixture";
      users.users.fixture = {
        isNormalUser = true;
        createHome = true;
      };
      home-manager = {
        useGlobalPkgs = true;
        useUserPackages = true;
        users.fixture = {
          home = {
            username = "fixture";
            homeDirectory = "/home/fixture";
            stateVersion = "25.11";
          };
        };
      };
      instaNix.monitor.enable = true;
      systemd.services.insta-nix-health-monitor.environment = {
        DOCTOR_PROFILE = "minimal";
        DOCTOR_FSTAB = "/etc/monitor-fstab";
        DOCTOR_MIN_FREE_BYTES = "1";
        DOCTOR_MIN_FREE_INODES = "1";
      };
      environment.systemPackages = [ pkgs.jq ];
    };
  };
  testScript = ''
    machine.start()
    machine.wait_for_unit("multi-user.target")

    # Fixture policy: the VM root and a disposable ext4 /boot are healthy.
    machine.succeed(
        "dd if=/dev/zero of=/boot.img bs=1M count=32",
        "mkfs.ext4 -F /boot.img",
        "mkdir -p /boot && mount -o loop /boot.img /boot",
    )
    machine.succeed(
        "printf '/dev/loop0 /boot ext4 defaults 0 0\\n/dev/root / %s defaults 0 0\\n' "
        "\"$(findmnt -nro FSTYPE --mountpoint /)\" > /etc/monitor-fstab"
    )

    # The VM has no system profile; the fixture provides the expected path.
    machine.succeed("mkdir -p /nix/var/nix/profiles && ln -sfn /run/current-system /nix/var/nix/profiles/system")

    # The real unit reports health and preserves the bounded timer.
    machine.succeed("systemctl start insta-nix-health-monitor.service")
    machine.succeed(
        "journalctl -u insta-nix-health-monitor.service -o cat | sed -n '/^{/,/^}/p' > /tmp/service-report.json"
    )
    machine.succeed("jq -e '.status == \"pass\"' /tmp/service-report.json")
    machine.succeed("systemctl cat insta-nix-health-monitor.service | grep -F 'TimeoutStartSec=2min'")
    machine.succeed("systemctl cat insta-nix-health-monitor.timer | grep -F 'OnCalendar=hourly'")

    # A failed unit must make the monitor run exit nonzero.
    machine.succeed("printf '[Service]\\nType=oneshot\\nExecStart=/bin/false\\n' > /run/systemd/system/monitor-fail.service")
    machine.succeed("systemctl daemon-reload")
    machine.fail("systemctl start monitor-fail.service")
    machine.fail("systemctl start insta-nix-health-monitor.service")
    machine.succeed("systemctl reset-failed insta-nix-health-monitor.service monitor-fail.service")
    machine.succeed("systemctl start insta-nix-health-monitor.service")
  '';
}
