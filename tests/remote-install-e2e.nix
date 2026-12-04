{ pkgs, ... }:
let
  rootUuid = "5f1e333a-4722-4363-a5ff-ec6848001bca";
  bootUuid = "A014-2D38";
  vaultUuid = "e9d27e90-0cc0-4268-ab29-580dec2f3b85";
  keys = import (pkgs.path + "/nixos/tests/ssh-keys.nix") pkgs;
  installer = ../install;
  target =
    (pkgs.nixos (
      { modulesPath, ... }:
      {
        imports = [ (modulesPath + "/testing/test-instrumentation.nix") ];
        networking.hostName = "insta-nix-installed";
        boot = {
          initrd.availableKernelModules = [
            "virtio_pci"
            "virtio_blk"
          ];
          kernelParams = [ "console=ttyS0" ];
          loader = {
            systemd-boot.enable = true;
            efi.canTouchEfiVariables = true;
          };
        };
        fileSystems = {
          "/" = {
            device = "/dev/disk/by-uuid/${rootUuid}";
            fsType = "ext4";
          };
          "/boot" = {
            device = "/dev/disk/by-uuid/${bootUuid}";
            fsType = "vfat";
          };
          "/mnt/vault" = {
            device = "/dev/disk/by-uuid/${vaultUuid}";
            fsType = "ext4";
          };
        };
        services.openssh = {
          enable = true;
          ports = [ 2222 ];
          settings.PermitRootLogin = "prohibit-password";
        };
        users.users.root.openssh.authorizedKeys.keys = [ keys.snakeOilEd25519PublicKey ];
        environment.etc."fixture-ssh-key".source = keys.snakeOilEd25519PrivateKey;
        environment.systemPackages = [ pkgs.jq ];
        system.extraDependencies = [ installer ];
        documentation.enable = false;
        system.stateVersion = "25.11";
      }
    )).config.system.build.toplevel;
  isoMarker = pkgs.runCommand "fixture.iso" { nativeBuildInputs = [ pkgs.xorriso ]; } ''
    mkdir contents
    touch contents/fixture
    xorriso -as mkisofs -o "$out" contents
  '';
  makeFixture = pkgs.writeShellScript "make-remote-install-fixture" ''
        set -euo pipefail
        mkdir -p /run/release-stage /iso /mnt
        mkfs.ext4 -F /dev/disk/by-id/virtio-staging-test
        mount /dev/disk/by-id/virtio-staging-test /run/release-stage
        mount -o loop,ro "$1" /iso
        cd /run/release-stage
        git init --quiet source
        echo fixture > source/README
        git -C source add README
        git -C source -c user.name=fixture -c user.email=fixture@example.invalid commit --quiet -m fixture
        git -C source bundle create "$PWD/source.bundle" HEAD
        revision="$(git -C source rev-parse HEAD)"
        printf '%s\n' "$revision" fixture "${target}" \
          "/dev/disk/by-uuid/${rootUuid}" "/dev/disk/by-uuid/${bootUuid}" "/dev/disk/by-uuid/${vaultUuid}" > release
        cat > inventory.json <<'JSON'
    {
      "schemaVersion": 1,
      "kind": "insta-nix-inventory-sidecar",
      "inventory": {
        "schemaVersion": 1,
        "hostId": "remote-install-e2e",
        "profile": "remote-install-e2e",
        "architecture": "x86_64-linux",
        "os": { "wholeDiskById": "/dev/disk/by-id/virtio-install-test", "serial": "install-test" },
        "rootFsUuid": "${rootUuid}",
        "rootFs": { "device": "/dev/disk/by-uuid/${rootUuid}", "uuid": "${rootUuid}", "fsType": "ext4", "mountPoint": "/", "parentById": "/dev/disk/by-id/virtio-install-test-part2" },
        "espFatVolumeUuid": "${bootUuid}",
        "esp": { "device": "/dev/disk/by-uuid/${bootUuid}", "uuid": "${bootUuid}", "fsType": "vfat", "mountPoint": "/boot", "parentById": "/dev/disk/by-id/virtio-install-test-part1" },
        "vaultFsUuid": "${vaultUuid}",
        "vault": { "physicalById": "/dev/disk/by-id/virtio-vault-test", "serial": "vault-test", "device": "/dev/disk/by-uuid/${vaultUuid}", "uuid": "${vaultUuid}", "fsType": "ext4", "mountPoint": "/mnt/vault", "parentById": "/dev/disk/by-id/virtio-vault-test" },
        "controller": { "publicKeyReference": "tests/remote-install-e2e.nix", "keyIncluded": false },
        "networkBootstrap": { "ethernetDhcp": true, "separateWifiBootstrap": true, "wifiBootstrapIncludesSecrets": false, "unauthenticated": false, "hostIdentityRequired": true },
        "expectedFilesystems": [],
        "noAutomaticDiskMutation": true,
        "revalidateBeforeDiskMutation": true
      },
      "identity": {
        "schemaVersion": 1,
        "hostId": "remote-install-e2e",
        "profile": "remote-install-e2e",
        "architecture": "x86_64-linux",
        "osWholeDiskById": "/dev/disk/by-id/virtio-install-test",
        "osSerial": "install-test",
        "rootFsUuid": "${rootUuid}",
        "espFatVolumeUuid": "${bootUuid}",
        "vaultPhysicalById": "/dev/disk/by-id/virtio-vault-test",
        "vaultSerial": "vault-test",
        "vaultFsUuid": "${vaultUuid}"
      }
    }
    JSON
        closure="$(nix-store --query --requisites "${target}")"
        mapfile -t paths <<< "$closure"
        nix-store --export "''${paths[@]}" > closure.nar
        sha256sum closure.nar source.bundle release inventory.json > SHA256SUMS
        sha256sum SHA256SUMS | cut -d ' ' -f1 > digest
  '';
in
{
  name = "remote-install-e2e";
  globalTimeout = 360;
  nodes.machine = {
    boot.loader = {
      systemd-boot.enable = true;
      efi.canTouchEfiVariables = true;
    };
    virtualisation = {
      useBootLoader = true;
      useEFIBoot = true;
      memorySize = 4096;
      additionalPaths = [ target ];
      emptyDiskImages = [
        {
          size = 4096;
          driveConfig.deviceExtraOpts.serial = "install-test";
        }
        {
          size = 256;
          driveConfig.deviceExtraOpts.serial = "vault-test";
        }
        {
          size = 1024;
          driveConfig.deviceExtraOpts.serial = "staging-test";
        }
      ];
    };
    environment.systemPackages = with pkgs; [
      dosfstools
      e2fsprogs
      efibootmgr
      git
      jq
      nixos-install-tools
    ];
    system.extraDependencies = [
      installer
      isoMarker
      makeFixture
    ];
  };
  testScript = ''
    machine.start(allow_reboot=True)
    machine.succeed(
        "udevadm settle",
        "${makeFixture} ${isoMarker}",
        "mkfs.ext4 -F -U ${vaultUuid} /dev/disk/by-id/virtio-vault-test",
        "mount /dev/disk/by-id/virtio-vault-test /mnt",
        "echo saved > /mnt/sentinel",
        "umount /mnt",
    )
    disk = "/dev/disk/by-id/virtio-install-test"
    setup = "${pkgs.bash}/bin/bash ${installer}/install-release.sh /run/release-stage $(cat /run/release-stage/digest)"
    machine.succeed(
        f"echo 'ERASE install-test' | {setup} --prepare-disk {disk} install-test",
        f"mount {disk}-part2 /mnt",
        "mkdir /mnt/boot",
        f"mount {disk}-part1 /mnt/boot",
        "mkdir -p /mnt/vault",
        "mount /dev/disk/by-id/virtio-vault-test /mnt/vault",
        f"{setup} --install-mounted {disk} install-test",
        "mkdir -p /mnt/etc/fixture-release",
        "cp /run/release-stage/{release,inventory.json,SHA256SUMS,digest} /mnt/etc/fixture-release/",
        "git -C /mnt/etc/nixos rev-parse --is-inside-work-tree",
        rf"efibootmgr --create-only -d {disk} -p 1 -L InstaNixFixture -l '\EFI\BOOT\BOOTX64.EFI'",
        "efibootmgr --bootnext $(efibootmgr | grep InstaNixFixture | cut -c5-8)",
    )
    machine.reboot()
    machine.wait_for_unit("sshd.service")
    machine.succeed(
        "test $(hostname) = insta-nix-installed",
        "grep -Fx saved /mnt/vault/sentinel",
        "install -m 0600 /etc/fixture-ssh-key /run/fixture-ssh-key",
        "timeout 20s ssh -n -i /run/fixture-ssh-key -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o BatchMode=yes -p 2222 root@127.0.0.1 true",
        "${pkgs.bash}/bin/bash ${installer}/install-release.sh /etc/fixture-release $(cat /etc/fixture-release/digest) --verify",
    )
  '';
}
