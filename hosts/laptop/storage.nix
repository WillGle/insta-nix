{ config, pkgs, ... }:
{
  fileSystems = {

    "/" = {
      device = "/dev/disk/by-uuid/b5f0913c-4e19-4a52-a106-09a3198567da";
      fsType = "ext4";
      options = [ "noatime" ];
    };
    "/boot" = {
      device = "/dev/disk/by-uuid/63BC-338F";
      fsType = "vfat";
      options = [
        "fmask=0077"
        "dmask=0077"
      ];
    };
    "/mnt/vault" = {
      device = "/dev/disk/by-uuid/4c4083c8-9147-4c51-ab4a-8d374f4d9316";
      fsType = "ext4";
      options = [
        "noatime"
        "nofail"
        "x-systemd.device-timeout=5s"
      ];
    };

  };

  systemd.services.insta-nix-vault-directories = {
    description = "Provision user directories on the mounted Vault";
    wantedBy = [ "mnt-vault.mount" ];
    bindsTo = [ "mnt-vault.mount" ];
    after = [ "mnt-vault.mount" ];
    serviceConfig.Type = "oneshot";
    path = [
      pkgs.coreutils
      pkgs.util-linux
    ];
    script = ''
      set -eu
      actual="$(findmnt -nro MAJ:MIN --mountpoint /mnt/vault)"
      expected="$(lsblk -dnro MAJ:MIN -- ${config.fileSystems."/mnt/vault".device})"
      test -n "$expected" && test "$actual" = "$expected" || exit 1
      test "$(stat -c %u /mnt/vault)" = 0
      permissions="$(stat -c %a /mnt/vault)"
      (( (8#$permissions & 022) == 0 ))
      for name in data lmstudio-models; do
        dir="/mnt/vault/$name"
        test ! -L "$dir"
        install -m 0750 -o ${config.primaryUser.username} -g users -d -- "$dir"
      done
    '';
  };

  services.smartd.enable = true;
  environment.systemPackages = with pkgs; [
    nvme-cli
    smartmontools
  ];

  # zram is configured separately by the workstation power module.
  swapDevices = [
    {
      device = "/var/lib/swapfile";
      size = 10 * 1024;
    }
  ];
}
