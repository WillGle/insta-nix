#!/usr/bin/env bash
# Called by install.sh after validating the release manifest.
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
for utility in sfdisk mkfs.ext4 mkfs.fat udevadm; do
  command -v "$utility" >/dev/null || die "missing utility: $utility"
done
if findmnt -n --mountpoint /mnt >/dev/null; then
  die 'unmount the existing target under /mnt first'
fi
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
exec 9>/run/insta-nix-install.lock
flock -n 9 || die 'another Insta-Nix install is running'
bash "$script_dir/preflight.sh" "$disk_id" "$serial" "$protected_uuid"
disk="$(realpath -e -- "$disk_id")"
for binding in "$root_binding" "$boot_binding"; do
  if [[ -b "$binding" && "$(lsblk -dnro PKNAME -- "$binding")" != "${disk##*/}" ]]; then
    die "release UUID is already in use on another disk: $binding"
  fi
done

printf 'Type ERASE %s to partition %s: ' "$serial" "$disk_id" >&2
IFS= read -r answer || die 'confirmation required'
[[ "$answer" == "ERASE $serial" ]] || die 'confirmation did not match the target serial'
bash "$script_dir/preflight.sh" "$disk_id" "$serial" "$protected_uuid"
[[ "$(realpath -e -- "$disk_id")" == "$disk" ]] || die 'disk mapping changed'
sfdisk --wipe always --wipe-partitions always -- "$disk_id" <<'TABLE'
label: gpt
size=512MiB, type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B
type=0FC63DAF-8483-4772-8E79-3D69D8477DE4
TABLE
udevadm settle --timeout=15
for partition in "$disk_id-part1" "$disk_id-part2"; do
  [[ -b "$partition" && "$(lsblk -dnro PKNAME -- "$partition")" == "${disk##*/}" ]] ||
    die "cannot identify the newly created partition: $partition"
done
[[ "$(realpath -e -- "$disk_id")" == "$disk" ]] || die 'disk mapping changed'
volume_id="${boot_binding##*/}"
mkfs.fat -F 32 -i "${volume_id//-/}" -- "$disk_id-part1"
mkfs.ext4 -U "${root_binding##*/}" -- "$disk_id-part2"
udevadm trigger --action=change "$(realpath -e "$disk_id-part1")" "$(realpath -e "$disk_id-part2")"
udevadm settle --timeout=15
printf 'Partitioned %s. Mount %s at /mnt and %s at /mnt/boot.\n' "$disk_id" "$root_binding" "$boot_binding"
