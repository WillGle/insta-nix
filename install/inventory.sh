#!/usr/bin/env bash
# D01 read-only inventory and disk-safety checks.  No command in this file
# mutates a disk.  Every uncertain observation is a hard failure.
set -euo pipefail
export LC_ALL=C

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

need() { command -v "$1" >/dev/null 2>&1 || die "required utility unavailable: $1"; }

canonical_device() {
  local value="$1" real kind
  [[ "$value" == /dev/* ]] || die 'device is not under /dev'
  real="$(realpath -e -- "$value" 2>/dev/null)" || die 'device identity unavailable'
  [[ "$real" == /dev/* && -b "$real" ]] || die 'device is not a block device'
  kind="$(lsblk -dnro TYPE -- "$real" 2>/dev/null)" || die 'cannot inspect block device type'
  [[ -n "$kind" ]] || die 'cannot determine block device type'
  printf '%s\n' "$real"
}

# Convert a mount source to its owning whole disk.  Return nonzero for
# non-block mounts; callers must never treat those as proof of separation.
mount_source_disk() {
  local source="$1" real kind parent
  source="${source%%[*}"
  [[ -n "$source" && "$source" == /dev/* ]] || return 1
  real="$(realpath -e -- "$source" 2>/dev/null)" || return 1
  [[ "$real" == /dev/* && -b "$real" ]] || return 1
  kind="$(lsblk -dnro TYPE -- "$real" 2>/dev/null)" || return 1
  [[ -n "$kind" ]] || return 1
  case "$kind" in
    disk) printf '%s\n' "$real" ;;
    part)
      parent="$(lsblk -dnro PKNAME -- "$real" 2>/dev/null)" || return 1
      [[ -n "$parent" ]] || return 1
      printf '/dev/%s\n' "$parent"
      ;;
    *) return 1 ;;
  esac
}

whole_disk() {
  local real kind parent
  real="$(canonical_device "$1")"
  kind="$(lsblk -dnro TYPE -- "$real")" || die 'cannot inspect target type'
  case "$kind" in
    disk) printf '%s\n' "$real" ;;
    part)
      parent="$(lsblk -dnro PKNAME -- "$real")" || die 'cannot inspect target parent'
      [[ -n "$parent" ]] || die 'cannot identify target parent disk'
      printf '/dev/%s\n' "$parent"
      ;;
    *) die 'target is not a whole disk' ;;
  esac
}

list_mounted_disks() {
  local source disk
  while IFS= read -r source; do
    if disk="$(mount_source_disk "$source" 2>/dev/null)"; then
      printf '%s\n' "$disk"
    fi
  done < <(findmnt -rn -o SOURCE 2>/dev/null)
}

# Reject using the target disk for current root, /nix/store, EFI, /iso, or any
# other current Live-media ancestry. A target mounted at /mnt is not itself
# Live media; callers separately check mounts and serial identity.
check_live_ancestry() {
  local target source root_source root_disk mounted iso_source iso_disk
  need findmnt
  need realpath
  need lsblk
  [[ -n "$1" ]] || die 'target disk is empty'
  target="$(canonical_device "$1" 2>/dev/null)" || die 'cannot inspect target disk'
  root_source="$(findmnt -nro SOURCE --mountpoint / 2>/dev/null)" || die 'cannot inspect current root'
  [[ -n "$root_source" ]] || die 'cannot determine current root source'
  local current_live_known=0
  if root_disk="$(mount_source_disk "$root_source" 2>/dev/null)"; then
    current_live_known=1
    [[ "$target" != "$root_disk" ]] || die 'target is current Live media'
  fi
  if iso_source="$(findmnt -nro SOURCE --mountpoint /iso 2>/dev/null)"; then
    current_live_known=1
    if iso_disk="$(mount_source_disk "$iso_source" 2>/dev/null)"; then
      [[ "$target" != "$iso_disk" ]] || die 'target is current Live media'
    fi
    # NixOS Live ISO9660 may be loop-backed or CD-ROM backed. The /iso mount
    # itself is explicit current-Live-media evidence even when no parent disk
    # can be inferred; callers still require a distinct target disk.
    [[ "$(findmnt -nro FSTYPE --mountpoint /iso 2>/dev/null)" == iso9660 ]] || current_live_known=0
  fi
  (( current_live_known )) || die 'cannot determine current Live media ancestry'
  # Other current-root ancestry. Missing mountpoints are simply absent;
  # present block-backed mountpoints are checked against the target.
  for source in     "$(findmnt -nro SOURCE --mountpoint /run/booted-system 2>/dev/null || true)"     "$(findmnt -nro SOURCE --mountpoint /nix/store 2>/dev/null || true)"     "$(findmnt -nro SOURCE --mountpoint /boot 2>/dev/null || true)"; do
    [[ -z "$source" ]] && continue
    if mounted="$(mount_source_disk "$source" 2>/dev/null)"; then
      [[ "$mounted" != "$target" ]] || die 'target is current Live media'
    fi
  done
}

check_swap() {
  local disk="$1" swapdev swap_source mounts
  need lsblk
  # lsblk marks swap and /proc/swaps provides an independent check.
  mounts="$(lsblk -nro MOUNTPOINTS -- "$disk" 2>/dev/null)" || die 'cannot inspect swap mounts'
  if grep -E '\[SWAP\]|\[swap\]|swap' <<< "$mounts" >/dev/null; then
    die 'target disk or descendant is mounted or used as swap'
  fi
  [[ -r /proc/swaps ]] || die 'cannot inspect swap'
  while read -r swapdev _; do
    [[ "$swapdev" == Filename ]] && continue
    [[ -n "$swapdev" ]] || continue
    if swap_source="$(mount_source_disk "$swapdev" 2>/dev/null)"; then
      [[ "$swap_source" != "$disk" ]] || die 'target disk or descendant is mounted or used as swap'
    else
      # Unknown swap backing cannot prove the target is unrelated.
      die 'cannot determine swap backing storage'
    fi
  done < /proc/swaps
}

check_holders() {
  local disk="$1" dev holders output
  need find
  need lsblk
  output="$(lsblk -nro MAJ:MIN -- "$disk" 2>/dev/null)" || die 'cannot inspect device mappings'
  [[ -n "$output" ]] || die 'cannot determine device mappings'
  while IFS= read -r dev; do
    [[ -n "$dev" ]] || continue
    holders="/sys/dev/block/$dev/holders"
    [[ -d "$holders" ]] || die 'cannot inspect device holders'
    if find "$holders" -mindepth 1 -maxdepth 1 -print -quit | grep -q .; then
      die 'active device mapping depends on target'
    fi
  done <<< "$output"
}

check_no_mounts() {
  local disk="$1" output
  output="$(lsblk -nro MOUNTPOINTS -- "$disk" 2>/dev/null)" || die 'cannot inspect mounted descendants'
  if grep -q '[^[:space:]]' <<< "$output"; then
    die 'target disk or descendant is mounted or used as swap'
  fi
  if findmnt -nr -o TARGET -- "$disk" 2>/dev/null | grep -q '[^[:space:]]'; then
    die 'target disk or descendant is mounted or used as swap'
  fi
}

check_readonly() {
  local disk="$1" value output
  output="$(lsblk -nro RO -- "$disk" 2>/dev/null)" || die 'cannot inspect read-only state'
  [[ -n "$output" ]] || die 'cannot determine read-only state'
  while IFS= read -r value; do
    [[ "$value" == 0 ]] || die 'target or descendant is read-only'
  done <<< "$output"
}

check_unique_uuids() {
  local disk="$1" output duplicates
  need lsblk
  output="$(lsblk -nro UUID 2>/dev/null)" || die 'cannot inspect filesystem UUIDs'
  duplicates="$(grep -E '[^[:space:]]' <<< "$output" | tr '[:upper:]' '[:lower:]' | sort | uniq -d || true)"
  [[ -z "$duplicates" ]] || die 'duplicate filesystem UUIDs are ambiguous'
  output="$(lsblk -nro PARTUUID 2>/dev/null)" || die 'cannot inspect partition UUIDs'
  duplicates="$(grep -E '[^[:space:]]' <<< "$output" | tr '[:upper:]' '[:lower:]' | sort | uniq -d || true)"
  [[ -z "$duplicates" ]] || die 'duplicate partition UUIDs are ambiguous'
}

# check-disk DISK SERIAL [PROTECTED_FS_UUID] [INVENTORY_JSON]
check_disk() {
  local disk_id="$1" expected_serial="$2" protected_uuid="${3:-}" inventory="${4:-}"
  local disk serial expected_os_disk expected_serial_inventory expected_vault_disk target_uuids duplicate
  [[ "$disk_id" =~ ^/dev/disk/by-id/[^/]+$ ]] || die 'specify a whole-disk /dev/disk/by-id path'
  [[ -n "$expected_serial" ]] || die 'expected serial is required'
  [[ -z "$protected_uuid" || "$protected_uuid" =~ ^[[:xdigit:]-]+$ ]] || die 'invalid protected filesystem UUID'
  need udevadm
  need realpath
  need lsblk
  need findmnt
  need grep
  need sort
  need uniq
  udevadm settle --timeout=10 || die 'udev did not settle'
  [[ -L "$disk_id" && -b "$disk_id" ]] || die 'target by-id device unavailable'
  disk="$(canonical_device "$disk_id")"
  [[ "$(lsblk -dnro TYPE -- "$disk" 2>/dev/null)" == disk ]] || die 'target is not a whole disk'
  serial="$(lsblk -dno SERIAL -- "$disk" 2>/dev/null | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')" || die 'cannot inspect target serial'
  [[ "$serial" == "$expected_serial" ]] || die 'disk serial does not match'
  [[ "$(lsblk -dnro RO -- "$disk" 2>/dev/null)" == 0 ]] || die 'target is read-only'
  check_live_ancestry "$disk"
  check_no_mounts "$disk"
  check_swap "$disk"
  check_holders "$disk"
  check_readonly "$disk"
  check_unique_uuids "$disk"
  target_uuids="$(lsblk -nro UUID -- "$disk" 2>/dev/null)" || die 'cannot inspect target filesystem UUIDs'
  if [[ -n "$protected_uuid" ]] && grep -Fixq -i -- "$protected_uuid" <<< "$target_uuids"; then
    die 'target contains the protected filesystem'
  fi
  if [[ -n "$inventory" ]]; then
    need jq
    jq -e '.schemaVersion == 1 and .inventory.schemaVersion == 1' "$inventory" >/dev/null || die 'invalid inventory sidecar'
    expected_os_disk="$(jq -er '.identity.osWholeDiskById' "$inventory" 2>/dev/null)" || die 'inventory OS identity unavailable'
    expected_serial_inventory="$(jq -er '.identity.osSerial' "$inventory" 2>/dev/null)" || die 'inventory OS serial unavailable'
    expected_vault_disk="$(jq -er '.identity.vaultPhysicalById' "$inventory" 2>/dev/null)" || die 'inventory Vault identity unavailable'
    [[ "$disk_id" == "$expected_os_disk" && "$disk" == "$(canonical_device "$expected_os_disk" 2>/dev/null)" ]] || die 'target is not the inventory OS disk'
    [[ "$serial" == "$expected_serial_inventory" ]] || die 'disk serial does not match inventory'
    [[ "$disk" != "$(canonical_device "$expected_vault_disk" 2>/dev/null)" ]] || die 'OS and Vault disks are not distinct'
  fi
  # Re-read canonical identity and serial as the final safety observation.
  [[ "$(realpath -e -- "$disk_id" 2>/dev/null)" == "$disk" ]] || die 'disk mapping changed'
  [[ "$(lsblk -dnro TYPE -- "$disk" 2>/dev/null)" == disk ]] || die 'target type changed'
  [[ "$(lsblk -dno SERIAL -- "$disk" 2>/dev/null | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')" == "$serial" ]] || die 'disk serial changed'
  [[ "$(lsblk -dnro RO -- "$disk" 2>/dev/null)" == 0 ]] || die 'target became read-only'
}

# verify-vault INVENTORY [TARGET_DISK] [PROTECTED_UUID]
verify_vault() {
  local inventory="$1" target="${2:-}" protected_uuid="${3:-}"
  local vault_disk vault_serial vault_uuid canonical_vault canonical_target uuids duplicate lsblk_uuids mounts
  need jq
  need realpath
  need lsblk
  [[ -f "$inventory" ]] || die 'inventory sidecar unavailable'
  jq -e '.schemaVersion == 1 and .inventory.schemaVersion == 1 and .inventory.vault.fsType == "ext4"' "$inventory" >/dev/null || die 'invalid Vault inventory'
  vault_disk="$(jq -er '.identity.vaultPhysicalById' "$inventory" 2>/dev/null)" || die 'Vault physical identity unavailable'
  vault_serial="$(jq -er '.identity.vaultSerial' "$inventory" 2>/dev/null)" || die 'Vault serial unavailable'
  vault_uuid="$(jq -er '.identity.vaultFsUuid' "$inventory" 2>/dev/null)" || die 'Vault filesystem UUID unavailable'
  [[ "$vault_uuid" =~ ^[[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12}$ ]] || die 'invalid Vault filesystem UUID'
  [[ -n "$protected_uuid" && "${protected_uuid,,}" != "${vault_uuid,,}" ]] && die 'protected Vault UUID mismatch'
  [[ -L "$vault_disk" && -b "$vault_disk" ]] || die 'protected Vault physical disk is absent'
  canonical_vault="$(canonical_device "$vault_disk" 2>/dev/null)" || die 'protected Vault physical disk is unavailable'
  [[ "$(lsblk -dnro TYPE -- "$canonical_vault" 2>/dev/null)" == disk ]] || die 'protected Vault is not a whole disk'
  [[ "$(lsblk -dno SERIAL -- "$canonical_vault" 2>/dev/null | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')" == "$vault_serial" ]] || die 'protected Vault serial does not match'
  [[ "$(lsblk -dnro RO -- "$canonical_vault" 2>/dev/null)" == 0 ]] || die 'protected Vault disk is read-only'
  lsblk_uuids="$(lsblk -nro UUID -- "$canonical_vault" 2>/dev/null)" || die 'cannot inspect protected Vault filesystems'
  uuids="$lsblk_uuids
$(findmnt -nro UUID -S "$canonical_vault" 2>/dev/null || true)"
  grep -Fxqi -- "$vault_uuid" <<< "$uuids" || die 'protected Vault filesystem UUID is absent'
  duplicate="$(grep -E '[^[:space:]]' <<< "$lsblk_uuids" | tr '[:upper:]' '[:lower:]' | sort | uniq -d || true)"
  [[ -z "$duplicate" ]] || die 'duplicate filesystem UUIDs on protected Vault'
  if [[ -n "$target" ]]; then
    canonical_target="$(canonical_device "$target" 2>/dev/null)" || die 'cannot inspect OS target'
    [[ "$canonical_target" != "$canonical_vault" ]] || die 'OS target contains protected Vault'
  fi
  mounts="$(lsblk -nro MOUNTPOINTS -- "$canonical_vault" 2>/dev/null)" || die 'cannot inspect protected Vault mounts'
  if grep -E '\[SWAP\]|\[swap\]|swap' <<< "$mounts" >/dev/null; then
    die 'protected Vault cannot be swap'
  fi
}

# check-mounted-disk DISK SERIAL [PROTECTED_UUID] [INVENTORY_JSON]
check_mounted_disk() {
  local disk_id="$1" expected_serial="$2" protected_uuid="${3:-}" inventory="${4:-}"
  local disk serial uuids duplicate expected_vault
  [[ "$disk_id" =~ ^/dev/disk/by-id/[^/]+$ ]] || die 'specify a whole-disk /dev/disk/by-id path'
  [[ -n "$expected_serial" ]] || die 'expected serial is required'
  need realpath
  need lsblk
  need findmnt
  [[ -L "$disk_id" && -b "$disk_id" ]] || die 'target by-id device unavailable'
  disk="$(canonical_device "$disk_id" 2>/dev/null)" || die 'cannot inspect OS target'
  [[ "$(lsblk -dnro TYPE -- "$disk" 2>/dev/null)" == disk ]] || die 'target is not a whole disk'
  serial="$(lsblk -dno SERIAL -- "$disk" 2>/dev/null | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')" || die 'cannot inspect target serial'
  [[ "$serial" == "$expected_serial" ]] || die 'disk serial does not match'
  [[ "$(lsblk -dnro RO -- "$disk" 2>/dev/null)" == 0 ]] || die 'target is read-only'
  check_live_ancestry "$disk"
  check_swap "$disk"
  check_holders "$disk"
  check_readonly "$disk"
  check_unique_uuids "$disk"
  uuids="$(lsblk -nro UUID -- "$disk" 2>/dev/null)" || die 'cannot inspect target filesystem UUIDs'
  if [[ -n "$protected_uuid" ]] && grep -Fixq -i -- "$protected_uuid" <<< "$uuids"; then
    die 'target contains the protected filesystem'
  fi
  if [[ -n "$inventory" ]]; then
    local expected_os_disk
    need jq
    jq -e '.schemaVersion == 1 and .inventory.schemaVersion == 1' "$inventory" >/dev/null || die 'invalid inventory sidecar'
    expected_os_disk="$(jq -er '.identity.osWholeDiskById' "$inventory" 2>/dev/null)" || die 'inventory OS identity unavailable'
    expected_vault="$(jq -er '.identity.vaultPhysicalById' "$inventory" 2>/dev/null)" || die 'inventory Vault identity unavailable'
    [[ "$disk_id" == "$expected_os_disk" && "$disk" == "$(canonical_device "$expected_os_disk" 2>/dev/null)" ]] || die 'target is not the inventory OS disk'
    [[ "$disk" != "$(canonical_device "$expected_vault" 2>/dev/null)" ]] || die 'OS target contains protected Vault'
  fi
  [[ "$(realpath -e -- "$disk_id" 2>/dev/null)" == "$disk" ]] || die 'disk mapping changed'
  [[ "$(lsblk -dno SERIAL -- "$disk" 2>/dev/null | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')" == "$serial" ]] || die 'disk serial changed'
  [[ "$(lsblk -dnro RO -- "$disk" 2>/dev/null)" == 0 ]] || die 'target became read-only'
}

# check-booted-disk DISK SERIAL INVENTORY: read-only verification on the
# installed system. Unlike preflight, the intended root disk is mounted.
check_booted_disk() {
  local disk_id="$1" expected_serial="$2" inventory="$3"
  local disk serial root esp vault binding mountpoint expected actual parent device
  need jq
  need lsblk
  need findmnt
  need realpath
  verify_sidecar "$inventory"
  [[ "$disk_id" =~ ^/dev/disk/by-id/[^/]+$ && -L "$disk_id" && -b "$disk_id" ]] || die 'boot target by-id device unavailable'
  [[ "$disk_id" == "$(jq -er '.identity.osWholeDiskById' "$inventory")" &&
     "$expected_serial" == "$(jq -er '.identity.osSerial' "$inventory")" ]] || die 'boot target differs from inventory'
  disk="$(canonical_device "$disk_id")" || die 'cannot inspect boot target'
  [[ "$(lsblk -dnro TYPE -- "$disk")" == disk ]] || die 'boot target is not a whole disk'
  serial="$(lsblk -dno SERIAL -- "$disk" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
  [[ -n "$serial" && "$serial" == "$expected_serial" ]] || die 'boot target serial does not match'
  check_unique_uuids "$disk"
  root="$(jq -er '.inventory.rootFs.device' "$inventory")"
  esp="$(jq -er '.inventory.esp.device' "$inventory")"
  vault="$(jq -er '.inventory.vault.device' "$inventory")"
  [[ "$root" == "/dev/disk/by-uuid/$(jq -er '.identity.rootFsUuid' "$inventory")" &&
     "$esp" == "/dev/disk/by-uuid/$(jq -er '.identity.espFatVolumeUuid' "$inventory")" &&
     "$vault" == "/dev/disk/by-uuid/$(jq -er '.identity.vaultFsUuid' "$inventory")" ]] || die 'boot filesystem bindings differ from inventory identity'
  [[ "$root" != "$esp" && "$root" != "$vault" && "$esp" != "$vault" ]] || die 'boot filesystem bindings are not distinct'
  for binding in "$root" "$esp" "$vault"; do
    [[ "$binding" =~ ^/dev/disk/by-uuid/[[:xdigit:]-]+$ && -b "$binding" ]] || die 'boot filesystem binding unavailable'
  done
  [[ "$(lsblk -dnro FSTYPE -- "$root")" == ext4 &&
     "$(lsblk -dnro FSTYPE -- "$esp")" == vfat &&
     "$(lsblk -dnro FSTYPE -- "$vault")" == ext4 ]] || die 'boot filesystem type mismatch'
  for device in "$root" "$esp"; do
    parent="$(lsblk -dnro PKNAME -- "$device")"
    [[ -n "$parent" && "$(realpath -e -- "/dev/$parent")" == "$disk" ]] || die 'root or ESP is not on the approved disk'
  done
  for binding in "$root:/" "$esp:/boot" "$vault:/mnt/vault"; do
    device="${binding%%:*}"
    mountpoint="${binding#*:}"
    expected="$(lsblk -dnro MAJ:MIN -- "$device")"
    actual="$(findmnt -nro MAJ:MIN --mountpoint "$mountpoint")" || die "missing boot mount: $mountpoint"
    [[ -n "$expected" && "$expected" == "$actual" && "$(findmnt -nro FSROOT --mountpoint "$mountpoint")" == / ]] || die "boot mount identity mismatch: $mountpoint"
  done
  verify_vault "$inventory" "$disk" "$(jq -er '.identity.vaultFsUuid' "$inventory")"
  [[ "$(realpath -e -- "$disk_id")" == "$disk" &&
     "$(lsblk -dno SERIAL -- "$disk" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')" == "$serial" ]] || die 'boot target identity changed'
}

# check-staging INVENTORY PATH [TARGET_DISK]
check_staging() {
  local inventory="$1" path="$2" target="${3:-}"
  local canonical staging_disk target_disk source majmin mounted
  need realpath
  need findmnt
  need lsblk
  [[ -n "$path" ]] || die 'bundle staging path is empty'
  canonical="$(realpath -e -- "$path" 2>/dev/null)" || die 'bundle staging storage is unavailable'
  [[ -d "$canonical" ]] || die 'bundle staging is not a directory'
  [[ "$canonical" == /mnt || "$canonical" == /mnt/* ]] && die 'bundle staging cannot be under /mnt'
  mounted="$(findmnt -nro SOURCE,MAJ:MIN --target "$canonical" 2>/dev/null)" || die 'cannot inspect bundle staging filesystem'
  [[ -n "$mounted" ]] || die 'cannot determine bundle staging storage'
  majmin="${mounted##* }"
  [[ "$majmin" =~ ^[0-9]+:[0-9]+$ ]] || die 'cannot determine bundle staging device'
  source="${mounted% *}"
  staging_disk="$(mount_source_disk "$source" 2>/dev/null)" || die 'bundle staging is not on a identifiable physical block device'
  if [[ -z "$target" ]]; then
    if [[ -f "$inventory" ]]; then
      target="$(jq -er '.identity.osWholeDiskById' "$inventory" 2>/dev/null || true)"
    fi
  fi
  [[ -n "$target" ]] || die 'cannot determine OS target for bundle staging separation'
  target_disk="$(canonical_device "$target" 2>/dev/null)" || die 'cannot inspect OS target storage'
  [[ "$staging_disk" != "$target_disk" ]] || die 'bundle staging is not physically separate from OS target'
}

verify_sidecar() {
  local file="$1"
  need jq
  [[ -f "$file" ]] || die 'inventory sidecar is missing'
  jq -e '
    .schemaVersion == 1 and
    .kind == "insta-nix-inventory-sidecar" and
    .inventory.schemaVersion == 1 and
    .inventory.noAutomaticDiskMutation == true and
    .inventory.revalidateBeforeDiskMutation == true and
    .inventory.controller.keyIncluded == false and
    .identity.schemaVersion == 1 and
    .identity.hostId == .inventory.hostId and
    .identity.profile == .inventory.profile and
    .identity.architecture == .inventory.architecture and
    .identity.osWholeDiskById == .inventory.os.wholeDiskById and
    .identity.osSerial == .inventory.os.serial and
    .identity.rootFsUuid == .inventory.rootFsUuid and
    .identity.espFatVolumeUuid == .inventory.espFatVolumeUuid and
    .identity.vaultPhysicalById == .inventory.vault.physicalById and
    .identity.vaultSerial == .inventory.vault.serial and
    .identity.vaultFsUuid == .inventory.vaultFsUuid
  ' "$file" >/dev/null || die 'invalid inventory sidecar schema or identity'
}

mode="${1:-}"
case "$mode" in
  check-disk)
    [[ $# -eq 4 || $# -eq 5 ]] || die 'usage: inventory.sh check-disk DISK SERIAL PROTECTED_UUID [INVENTORY]'
    check_disk "$2" "$3" "$4" "${5:-}"
    ;;
  verify-vault)
    [[ $# -eq 2 || $# -eq 3 || $# -eq 4 ]] || die 'usage: inventory.sh verify-vault INVENTORY [TARGET_DISK] [PROTECTED_UUID]'
    verify_vault "$2" "${3:-}" "${4:-}"
    ;;
  check-staging)
    [[ $# -eq 3 || $# -eq 4 ]] || die 'usage: inventory.sh check-staging INVENTORY PATH [TARGET_DISK]'
    check_staging "$2" "$3" "${4:-}"
    ;;
  check-mounted-disk)
    [[ $# -eq 4 || $# -eq 5 ]] || die 'usage: inventory.sh check-mounted-disk DISK SERIAL PROTECTED_UUID [INVENTORY]'
    check_mounted_disk "$2" "$3" "$4" "${5:-}"
    ;;
  check-booted-disk)
    [[ $# -eq 4 ]] || die 'usage: inventory.sh check-booted-disk DISK SERIAL INVENTORY'
    check_booted_disk "$2" "$3" "$4"
    ;;
  check-live-ancestry)
    [[ $# -eq 2 ]] || die 'usage: inventory.sh check-live-ancestry TARGET_DISK'
    check_live_ancestry "$2"
    ;;
  verify-sidecar)
    [[ $# -eq 2 ]] || die 'usage: inventory.sh verify-sidecar INVENTORY'
    verify_sidecar "$2"
    ;;
  *) die 'unknown inventory check' ;;
esac
