{ lib }:
let
  inherit (lib)
    all
    any
    hasPrefix
    hasSuffix
    isAttrs
    isBool
    isInt
    isList
    isString
    length
    removePrefix
    splitString
    ;

  nonEmpty = value: isString value && value != "";
  safeToken = value: nonEmpty value && builtins.match "^[A-Za-z0-9][A-Za-z0-9._-]*$" value != null;
  safeAbsolutePath =
    path:
    isString path
    && hasPrefix "/" path
    && (path == "/" || !hasSuffix "/" path)
    && !hasInfix "//" path
    && !hasInfix "\n" path
    && !hasInfix "\r" path
    && !hasInfix "\t" path
    && (
      path == "/"
      || lib.all (part: part != "" && part != "." && part != "..") (
        splitString "/" (removePrefix "/" path)
      )
    );
  hasInfix = infix: value: lib.hasInfix infix value;
  safeRelativePath =
    path:
    nonEmpty path
    && !hasPrefix "/" path
    && !hasSuffix "/" path
    && !hasInfix "//" path
    && !hasInfix "\n" path
    && !hasInfix "\r" path
    && !hasInfix "\t" path
    && lib.all (part: part != "" && part != "." && part != "..") (splitString "/" path);
  uuid =
    value:
    isString value
    &&
      builtins.match "^[[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12}$" value
      != null;
  fatUuid = value: isString value && builtins.match "^[[:xdigit:]]{4}-[[:xdigit:]]{4}$" value != null;
  lower = lib.toLower;
  normalizedUuid = lower;
  byId =
    value:
    safeAbsolutePath value
    && hasPrefix "/dev/disk/by-id/" value
    && !hasPrefix "/dev/disk/by-id/part" value
    && builtins.match "^/dev/disk/by-id/[^/]+$" value != null;
  byUuid = value: safeAbsolutePath value && hasPrefix "/dev/disk/by-uuid/" value;
  serial =
    value:
    nonEmpty value
    && !hasInfix "\n" value
    && !hasInfix "\r" value
    && !hasInfix "\t" value
    && !hasPrefix " " value
    && !hasSuffix " " value;
  noSecrets =
    value:
    !(hasInfix "PRIVATE KEY" (if isString value then value else ""))
    && !(hasInfix "BEGIN OPENSSH PRIVATE KEY" (if isString value then value else ""));

  require = condition: message: if condition then true else throw "inventory schema: ${message}";

  requireAttrSet = name: value: require (isAttrs value) "${name} must be an attribute set";

  validateExpectedFilesystem =
    entry:
    requireAttrSet "expectedFilesystems entry" entry
    && require (safeAbsolutePath (entry.mountPoint or "")) "expected mountPoint must be absolute"
    && require (nonEmpty (entry.device or "")) "expected filesystem device is required"
    && require (nonEmpty (entry.fsType or "")) "expected fsType is required"
    && require (nonEmpty (entry.uuid or "")) "expected filesystem UUID is required"
    && require (
      uuid (entry.uuid or "") || fatUuid (entry.uuid or "")
    ) "expected filesystem UUID is invalid"
    && require (isBool (entry.readOnly or false)) "expected readOnly must be boolean"
    && require (!(entry.readOnly or false)) "expected filesystem cannot be read-only"
    && require (isBool (entry.swap or false)) "expected swap must be boolean"
    && require (!(entry.swap or false)) "expected filesystem cannot be swap";

  validateExpectedFilesystems =
    entries: root: esp: vault:
    isList entries
    && entries != [ ]
    && length entries == length (lib.unique (map (entry: entry.mountPoint or "") entries))
    && length entries == length (lib.unique (map (entry: normalizedUuid (entry.uuid or "")) entries))
    && length entries == length (lib.unique (map (entry: lib.toLower (entry.device or "")) entries))
    && all validateExpectedFilesystem entries
    && !(any (entry: hasPrefix "/mnt/vault/" (entry.mountPoint or "")) entries)
    && any (
      entry:
      (entry.mountPoint or "") == "/"
      && lib.toLower (entry.device or "") == lib.toLower (root.device or "")
    ) entries
    && any (
      entry:
      (entry.mountPoint or "") == "/boot"
      && lib.toLower (entry.device or "") == lib.toLower (esp.device or "")
    ) entries
    && any (
      entry:
      (entry.mountPoint or "") == "/mnt/vault"
      && lib.toLower (entry.device or "") == lib.toLower (vault.device or "")
    ) entries;

  validate =
    inventory:
    let
      root = inventory.rootFs or { };
      esp = inventory.esp or { };
      vault = inventory.vault or { };
      os = inventory.os or { };
      controller = inventory.controller or { };
      network = inventory.networkBootstrap or { };
      expected = inventory.expectedFilesystems or [ ];
      rootUuid = inventory.rootFsUuid or "";
      espUuid = inventory.espFatVolumeUuid or "";
      vaultUuid = inventory.vaultFsUuid or "";
      uuids = map lower [
        rootUuid
        espUuid
        vaultUuid
      ];
    in
    requireAttrSet "inventory" inventory
    && require (isInt (inventory.schemaVersion or 0)) "schemaVersion must be integer 1"
    && require (inventory.schemaVersion == 1) "schemaVersion must be 1"
    && require (safeToken (inventory.hostId or "")) "hostId is required"
    && require (safeToken (inventory.profile or "")) "profile is required"
    && require ((inventory.architecture or "") == "x86_64-linux") "architecture must be x86_64-linux"
    && requireAttrSet "os" os
    && require (byId (os.wholeDiskById or "")) "os.wholeDiskById must be exact /dev/disk/by-id"
    && require (serial (os.serial or "")) "os.serial is required"
    && require (noSecrets (os.serial or "")) "os.serial must not contain key material"
    && require (uuid rootUuid) "rootFsUuid is invalid"
    && require (fatUuid espUuid) "espFatVolumeUuid is invalid"
    && require (uuid vaultUuid) "vaultFsUuid is invalid"
    && requireAttrSet "rootFs" root
    && requireAttrSet "esp" esp
    && requireAttrSet "vault" vault
    && require (byUuid (root.device or "")) "rootFs.device must use /dev/disk/by-uuid"
    && require (byUuid (esp.device or "")) "esp.device must use /dev/disk/by-uuid"
    && require (byUuid (vault.device or "")) "vault.device must use /dev/disk/by-uuid"
    && require ((root.fsType or "") == "ext4") "rootFs.fsType must be ext4"
    && require ((esp.fsType or "") == "vfat") "esp.fsType must be vfat"
    && require ((vault.fsType or "") == "ext4") "vault.fsType must be ext4"
    && require ((root.mountPoint or "") == "/") "rootFs.mountPoint must be /"
    && require ((esp.mountPoint or "") == "/boot") "esp.mountPoint must be /boot"
    && require ((vault.mountPoint or "") == "/mnt/vault") "vault.mountPoint must be /mnt/vault"
    && require (
      (root.uuid or "") != "" && lower (root.uuid or "") == lower rootUuid
    ) "rootFs.uuid must match rootFsUuid"
    && require (
      (esp.uuid or "") != "" && lower (esp.uuid or "") == lower espUuid
    ) "esp.uuid must match espFatVolumeUuid"
    && require (
      (vault.uuid or "") != "" && lower (vault.uuid or "") == lower vaultUuid
    ) "vault.uuid must match vaultFsUuid"
    && require (
      (root.device or "") == "/dev/disk/by-uuid/${rootUuid}"
      || (root.device or "") == "/dev/disk/by-uuid/${lower rootUuid}"
    ) "rootFs.device must bind rootFsUuid"
    && require (
      (esp.device or "") == "/dev/disk/by-uuid/${espUuid}"
      || (esp.device or "") == "/dev/disk/by-uuid/${lower espUuid}"
    ) "esp.device must bind espFatVolumeUuid"
    && require (
      (vault.device or "") == "/dev/disk/by-uuid/${vaultUuid}"
      || (vault.device or "") == "/dev/disk/by-uuid/${lower vaultUuid}"
    ) "vault.device must bind vaultFsUuid"
    && require (isBool (root.readOnly or false)) "rootFs.readOnly must be boolean"
    && require (!(root.readOnly or false)) "rootFs cannot be read-only"
    && require (isBool (esp.readOnly or false)) "esp.readOnly must be boolean"
    && require (!(esp.readOnly or false)) "esp cannot be read-only"
    && require (isBool (vault.readOnly or false)) "vault.readOnly must be boolean"
    && require (!(vault.readOnly or false)) "vault cannot be read-only"
    && require (!(root.swap or false)) "rootFs cannot be swap"
    && require (!(esp.swap or false)) "esp cannot be swap"
    && require (!(vault.swap or false)) "vault cannot be swap"
    && require (byId (vault.physicalById or "")) "vault.physicalById must be exact /dev/disk/by-id"
    && require (serial (vault.serial or "")) "vault.serial is required"
    && require (noSecrets (vault.serial or "")) "vault.serial must not contain key material"
    && require (byId (root.parentById or "")) "rootFs.parentById must be exact /dev/disk/by-id"
    && require (byId (esp.parentById or "")) "esp.parentById must be exact /dev/disk/by-id"
    && require (byId (vault.parentById or "")) "vault.parentById must be exact /dev/disk/by-id"
    && require (
      (root.parentById or "") != (os.wholeDiskById or "")
    ) "rootFs.parentById must be a partition, not the OS whole disk"
    && require (
      (esp.parentById or "") != (os.wholeDiskById or "")
    ) "esp.parentById must be a partition, not the OS whole disk"
    && require (
      (vault.parentById or "") != (vault.physicalById or "")
    ) "vault.parentById must be a partition, not the Vault whole disk"
    && require (
      (os.wholeDiskById or "") != (vault.physicalById or "")
    ) "OS and Vault whole disks must be distinct"
    && require (length (lib.unique uuids) == length uuids) "duplicate filesystem UUID bindings"
    && require (lower rootUuid != lower espUuid) "root and ESP UUIDs must differ"
    && require (lower rootUuid != lower vaultUuid) "root and Vault UUIDs must differ"
    && require (lower espUuid != lower vaultUuid) "ESP and Vault UUIDs must differ"
    && requireAttrSet "controller" controller
    && require (safeRelativePath (
      controller.publicKeyReference or ""
    )) "controller.publicKeyReference is required and must be repo-relative"
    && require (
      !hasPrefix "/" (controller.publicKeyReference or "")
    ) "controller key reference must not be absolute"
    && require (
      !hasInfix "PRIVATE KEY" (controller.publicKeyReference or "")
    ) "controller key reference must not contain key material"
    && require (isBool (controller.keyIncluded or false)) "controller.keyIncluded must be boolean"
    && require (!(controller.keyIncluded or false)) "controller key material must not be included"
    && requireAttrSet "networkBootstrap" network
    && require (isBool (network.ethernetDhcp or false)) "networkBootstrap.ethernetDhcp must be boolean"
    && require (network.ethernetDhcp or false) "networkBootstrap.ethernetDhcp is required"
    && require (isBool (
      network.separateWifiBootstrap or false
    )) "networkBootstrap.separateWifiBootstrap must be boolean"
    && require (network.separateWifiBootstrap or false) "separate Wi-Fi bootstrap policy is required"
    && require (isBool (
      network.wifiBootstrapIncludesSecrets or false
    )) "networkBootstrap.wifiBootstrapIncludesSecrets must be boolean"
    && require (!(network.wifiBootstrapIncludesSecrets or false)) "Wi-Fi secrets cannot be included"
    && require (isBool (
      network.unauthenticated or true
    )) "networkBootstrap.unauthenticated must be boolean"
    && require (!(network.unauthenticated or true)) "network bootstrap cannot be unauthenticated"
    && require (isBool (
      network.hostIdentityRequired or false
    )) "networkBootstrap.hostIdentityRequired must be boolean"
    && require (network.hostIdentityRequired or false) "host identity verification is required"
    && require (isList expected) "expectedFilesystems must be a list"
    && require (validateExpectedFilesystems expected root esp vault) "invalid expectedFilesystems"
    && require (isBool (
      inventory.noAutomaticDiskMutation or false
    )) "noAutomaticDiskMutation must be boolean"
    && require (inventory.noAutomaticDiskMutation or false) "noAutomaticDiskMutation must be true"
    && require (isBool (
      inventory.revalidateBeforeDiskMutation or false
    )) "revalidateBeforeDiskMutation must be boolean"
    && require (inventory.revalidateBeforeDiskMutation or false
    ) "revalidateBeforeDiskMutation must be true";
in
{
  inherit validate;
  validateInventory = validate;
}
