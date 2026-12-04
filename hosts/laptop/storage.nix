{ config, pkgs, ... }:
let
  inventory = config.instaNix.inventory;
in
{
  fileSystems = {
    "/" = {
      device = inventory.rootFs.device;
      fsType = inventory.rootFs.fsType;
      options = [ "noatime" ];
    };
    "/boot" = {
      device = inventory.esp.device;
      fsType = inventory.esp.fsType;
      options = [
        "fmask=0077"
        "dmask=0077"
      ];
    };
    "/mnt/vault" = {
      device = inventory.vault.device;
      fsType = inventory.vault.fsType;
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
      exec ${pkgs.bash}/bin/bash ${../../modules/system/storage/vault-directories.sh} /mnt/vault ${config.primaryUser.username}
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
