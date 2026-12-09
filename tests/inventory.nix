{
  lib,
  pkgs,
  laptopBaseConfig,
  ...
}:
let
  validator = import ../modules/lib/inventory.nix { inherit lib; };
  base = import ../hosts/laptop/inventory.nix { inherit lib; };
  reject = value: !(builtins.tryEval value).success;
  update = changes: lib.recursiveUpdate base changes;
  updateVault = changes: lib.recursiveUpdate base { vault = changes; };
  updateRoot = changes: lib.recursiveUpdate base { rootFs = changes; };
  updateController = changes: lib.recursiveUpdate base { controller = changes; };
  updateNetwork = changes: lib.recursiveUpdate base { networkBootstrap = changes; };
  updateOs = changes: lib.recursiveUpdate base { os = changes; };

  valid = validator.validate base == true;
  bootVerifierToolsPresent =
    builtins.all (package: builtins.elem package laptopBaseConfig.environment.systemPackages)
      [
        pkgs.git
        pkgs.jq
      ];
  schemaRejected = reject (validator.validate (base // { schemaVersion = 2; }));
  missingVaultRejected = reject (
    validator.validate (
      base
      // {
        vaultFsUuid = "";
        vault = { };
      }
    )
  );
  wrongVaultRejected = reject (
    validator.validate (
      lib.recursiveUpdate base {
        vault = {
          physicalById = base.os.wholeDiskById;
          parentById = base.os.wholeDiskById + "-part2";
          device = base.rootFs.device;
          uuid = base.rootFsUuid;
        };
        vaultFsUuid = base.rootFsUuid;
      }
    )
  );
  duplicateUuidRejected = reject (
    validator.validate (
      lib.recursiveUpdate base {
        vaultFsUuid = base.rootFsUuid;
        vault = {
          uuid = base.rootFsUuid;
          device = "/dev/disk/by-uuid/" + base.rootFsUuid;
        };
      }
    )
  );
  duplicateBindingRejected = reject (
    validator.validate (
      lib.recursiveUpdate base {
        expectedFilesystems = base.expectedFilesystems ++ [
          (builtins.head base.expectedFilesystems)
        ];
      }
    )
  );
  duplicateHostRejected = reject (
    validator.validate (update {
      hostId = "laptop laptop";
    })
  );
  noMutationRejected = reject (
    validator.validate (update {
      noAutomaticDiskMutation = false;
    })
  );
  noRevalidationRejected = reject (
    validator.validate (update {
      revalidateBeforeDiskMutation = false;
    })
  );
  keyMaterialRejected = reject (
    validator.validate (updateController {
      keyIncluded = true;
    })
  );
  wifiSecretsRejected = reject (
    validator.validate (updateNetwork {
      wifiBootstrapIncludesSecrets = true;
    })
  );
  readOnlyVaultRejected = reject (
    validator.validate (updateVault {
      readOnly = true;
    })
  );
  swapVaultRejected = reject (
    validator.validate (updateVault {
      swap = true;
    })
  );
  readOnlyRootRejected = reject (
    validator.validate (updateRoot {
      readOnly = true;
    })
  );
  targetAliasRejected = reject (
    validator.validate (updateOs {
      wholeDiskById = "/dev/nvme0n1";
    })
  );
in
pkgs.runCommand "check-inventory" { } ''
  test ${if valid then "1" else "0"} = 1
  test ${if bootVerifierToolsPresent then "1" else "0"} = 1
  test ${if schemaRejected then "1" else "0"} = 1
  test ${if missingVaultRejected then "1" else "0"} = 1
  test ${if wrongVaultRejected then "1" else "0"} = 1
  test ${if duplicateUuidRejected then "1" else "0"} = 1
  test ${if duplicateBindingRejected then "1" else "0"} = 1
  test ${if duplicateHostRejected then "1" else "0"} = 1
  test ${if noMutationRejected then "1" else "0"} = 1
  test ${if noRevalidationRejected then "1" else "0"} = 1
  test ${if keyMaterialRejected then "1" else "0"} = 1
  test ${if wifiSecretsRejected then "1" else "0"} = 1
  test ${if readOnlyVaultRejected then "1" else "0"} = 1
  test ${if swapVaultRejected then "1" else "0"} = 1
  test ${if readOnlyRootRejected then "1" else "0"} = 1
  test ${if targetAliasRejected then "1" else "0"} = 1
  touch $out
''
