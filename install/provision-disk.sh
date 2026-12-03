#!/usr/bin/env bash
# Called by install.sh after validating the release manifest.  Every disk
# mutation is immediately preceded by a fresh fail-closed safety check.
set -euo pipefail

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

(( EUID == 0 )) || die 'partitioning requires root'
[[ $# -eq 5 ]] || die 'expected disk identity, Vault UUID and release mount bindings'
disk_id="$1"
serial="$2"
protected_uuid="$3"
root_binding="$4"
boot_binding="$5"
[[ "$root_binding" =~ ^/dev/disk/by-uuid/[[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12}$ &&
   "$boot_binding" =~ ^/dev/disk/by-uuid/[[:xdigit:]]{4}-[[:xdigit:]]{4}$ ]] ||
  die 'automatic partitioning requires an ext4 UUID and FAT volume UUID'
for utility in sfdisk mkfs.ext4 mkfs.fat udevadm realpath lsblk awk find flock jq; do
  command -v "$utility" >/dev/null || die "missing utility: $utility"
done
if findmnt -n --mountpoint /mnt >/dev/null 2>&1; then
  die 'unmount the existing target under /mnt first'
fi
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
inventory_script="${INSTA_NIX_INVENTORY_SCRIPT:-$script_dir/inventory.sh}"
inventory="${INSTA_NIX_INVENTORY:-}"
if [[ -n "$inventory" ]]; then
  bash "$inventory_script" verify-sidecar "$inventory"
fi

exec 9>/run/insta-nix-install.lock
flock -n 9 || die 'another Insta-Nix install is running'

final_target_check() {
  bash "$inventory_script" check-disk "$disk_id" "$serial" "$protected_uuid" "$inventory"
  if [[ -n "$inventory" ]]; then
    bash "$inventory_script" verify-vault "$inventory" "$disk" "$protected_uuid"
    local expected_root expected_boot
    expected_root="$(jq -er '.inventory.rootFs.device' "$inventory" 2>/dev/null)"
    expected_boot="$(jq -er '.inventory.esp.device' "$inventory" 2>/dev/null)"
    [[ -z "$expected_root" || "$root_binding" == "$expected_root" ]] || die 'release root binding differs from inventory'
    [[ -z "$expected_boot" || "$boot_binding" == "$expected_boot" ]] || die 'release ESP binding differs from inventory'
  fi
  if [[ -n "${INSTA_NIX_BUNDLE:-}" ]]; then
    bash "$inventory_script" check-staging "$inventory" "$INSTA_NIX_BUNDLE" "$disk"
  fi
}

# First complete check, then explicit existing serial confirmation.
disk="$(realpath -e -- "$disk_id" 2>/dev/null)" || die 'disk identity unavailable'
final_target_check
printf 'Type ERASE %s to partition %s: ' "$serial" "$disk_id" >&2
IFS= read -r answer || die 'confirmation required'
[[ "$answer" == "ERASE $serial" ]] || die 'confirmation did not match the target serial'

# Fresh check immediately before sfdisk; no mutation occurs between it and sfdisk.
final_target_check
[[ "$(realpath -e -- "$disk_id" 2>/dev/null)" == "$disk" ]] || die 'disk mapping changed'
sfdisk --wipe always --wipe-partitions always -- "$disk" <<'TABLE'
label: gpt
size=512MiB, type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B
type=0FC63DAF-8483-4772-8E79-3D69D8477DE4
TABLE

# Discover partitions by parent and PARTN, never by enumeration order.
udevadm settle --timeout=15
parent_name="${disk##*/}"
part1="$(lsblk -nro PATH,PKNAME,PARTN -- "$disk" | awk -v p="$parent_name" '$2 == p && $3 == 1 { print $1 }')"
part2="$(lsblk -nro PATH,PKNAME,PARTN -- "$disk" | awk -v p="$parent_name" '$2 == p && $3 == 2 { print $1 }')"
[[ -n "$part1" && -n "$part2" && "$part1" != "$part2" ]] || die 'cannot identify created partitions'
[[ "$(lsblk -dnro PKNAME -- "$part1" 2>/dev/null)" == "$parent_name" ]] || die 'cannot identify first created partition'
[[ "$(lsblk -dnro PKNAME -- "$part2" 2>/dev/null)" == "$parent_name" ]] || die 'cannot identify second created partition'
[[ "$(lsblk -dnro TYPE -- "$part1" 2>/dev/null)" == part && "$(lsblk -dnro TYPE -- "$part2" 2>/dev/null)" == part ]] ||
  die 'created partitions are unavailable'

volume_id="${boot_binding##*/}"
volume_id="${volume_id//-/}"

# Revalidate after sfdisk and immediately before mkfs.fat.
final_target_check
[[ "$(lsblk -dnro PKNAME -- "$part1" 2>/dev/null)" == "$parent_name" ]] || die 'first partition mapping changed'
[[ -b "$part1" ]] || die 'first partition is unavailable'
mkfs.fat -F 32 -i "$volume_id" -- "$part1"
udevadm settle --timeout=15

# Revalidate after mkfs.fat and immediately before mkfs.ext4.
final_target_check
[[ "$(lsblk -dnro PKNAME -- "$part2" 2>/dev/null)" == "$parent_name" ]] || die 'second partition mapping changed'
[[ -b "$part2" ]] || die 'second partition is unavailable'
mkfs.ext4 -U "${root_binding##*/}" -- "$part2"
udevadm trigger --action=change "$part1" "$part2"
udevadm settle --timeout=15
printf 'Partitioned %s. Mount %s at /mnt and %s at /mnt/boot.\n' "$disk_id" "$root_binding" "$boot_binding"
