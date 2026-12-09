{ lib }:
let
  inventory = {
    schemaVersion = 1;
    schema = 1;
    hostId = "laptop";
    profile = "laptop";
    architecture = "x86_64-linux";

    # Exact current physical identities, verified read-only with lsblk/findmnt.
    # These are host-owned release inputs, not discovered or regenerated per run.
    os = {
      wholeDiskById = "/dev/disk/by-id/nvme-SM2P41C3_NVMe_ADATA_512GB_2M332L24S7G7";
      wholeDiskType = "nvme";
      serial = "2M332L24S7G7";
      wwn = "eui.0000000000000000707c180233022400";
    };

    rootFsUuid = "b5f0913c-4e19-4a52-a106-09a3198567da";
    rootFs = {
      device = "/dev/disk/by-uuid/b5f0913c-4e19-4a52-a106-09a3198567da";
      uuid = "b5f0913c-4e19-4a52-a106-09a3198567da";
      fsType = "ext4";
      mountPoint = "/";
      parentById = "/dev/disk/by-id/nvme-SM2P41C3_NVMe_ADATA_512GB_2M332L24S7G7-part2";
      readOnly = false;
      swap = false;
    };

    espFatVolumeUuid = "63BC-338F";
    esp = {
      device = "/dev/disk/by-uuid/63BC-338F";
      uuid = "63BC-338F";
      fsType = "vfat";
      mountPoint = "/boot";
      parentById = "/dev/disk/by-id/nvme-SM2P41C3_NVMe_ADATA_512GB_2M332L24S7G7-part1";
      readOnly = false;
      swap = false;
    };

    vaultFsUuid = "4c4083c8-9147-4c51-ab4a-8d374f4d9316";
    vault = {
      physicalById = "/dev/disk/by-id/nvme-YMTC_YMSS2ED08D25MC_YMB51T0JA242020165";
      serial = "YMB51T0JA242020165";
      wwn = "eui.a428b73e2585004a";
      wholeDiskType = "nvme";
      device = "/dev/disk/by-uuid/4c4083c8-9147-4c51-ab4a-8d374f4d9316";
      uuid = "4c4083c8-9147-4c51-ab4a-8d374f4d9316";
      fsType = "ext4";
      mountPoint = "/mnt/vault";
      parentById = "/dev/disk/by-id/nvme-YMTC_YMSS2ED08D25MC_YMB51T0JA242020165-part2";
      readOnly = false;
      swap = false;
    };

    controller = {
      # Reference only; key enrollment is separately owner-controlled. No key
      # material is copied into inventory/release, and production remains blocked
      # until hosts/laptop/ssh-keys.nix is non-empty and owner-approved.
      publicKeyReference = "hosts/laptop/ssh-keys.nix";
      keyIncluded = false;
      productionEnrollmentRequired = true;
      approved = false;
    };

    networkBootstrap = {
      ethernetDhcp = true;
      separateWifiBootstrap = true;
      wifiBootstrapIncludesSecrets = false;
      unauthenticated = false;
      hostIdentityRequired = true;
      temporaryAuthorizedUser = "owner-approved-only";
      noAutoFormat = true;
      noAutoInstallOnBoot = true;
    };

    expectedFilesystems = [
      {
        mountPoint = "/";
        device = "/dev/disk/by-uuid/b5f0913c-4e19-4a52-a106-09a3198567da";
        uuid = "b5f0913c-4e19-4a52-a106-09a3198567da";
        fsType = "ext4";
        readOnly = false;
        swap = false;
      }
      {
        mountPoint = "/boot";
        device = "/dev/disk/by-uuid/63BC-338F";
        uuid = "63BC-338F";
        fsType = "vfat";
        readOnly = false;
        swap = false;
      }
      {
        mountPoint = "/mnt/vault";
        device = "/dev/disk/by-uuid/4c4083c8-9147-4c51-ab4a-8d374f4d9316";
        uuid = "4c4083c8-9147-4c51-ab4a-8d374f4d9316";
        fsType = "ext4";
        readOnly = false;
        swap = false;
      }
    ];

    noAutomaticDiskMutation = true;
    revalidateBeforeDiskMutation = true;
  };

  validator = import ../../modules/lib/inventory.nix { inherit lib; };
in
assert validator.validate inventory;
inventory
