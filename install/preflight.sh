#!/usr/bin/env bash
# Check an unmounted whole disk before making partition changes.
set -euo pipefail

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

disk_id="${1:-}"
expected_serial="${2:-}"
protected_uuid="${3:-}"
[[ "$disk_id" =~ ^/dev/disk/by-id/[^/]+$ ]] ||
  die 'specify a whole-disk /dev/disk/by-id/ path'
[[ -n "$expected_serial" && $# -le 3 ]] ||
  die 'usage: preflight.sh DISK_BY_ID EXPECTED_SERIAL [PROTECTED_FILESYSTEM_UUID]'
[[ -z "$protected_uuid" || "$protected_uuid" =~ ^[[:xdigit:]-]+$ ]] ||
  die 'invalid protected filesystem UUID'
[[ -L "$disk_id" && -b "$disk_id" ]] || die "disk identity unavailable: $disk_id"
udevadm settle --timeout=10 || die 'udev did not settle'
disk="$(realpath -e -- "$disk_id")"
[[ "$(lsblk -dnro TYPE -- "$disk")" == disk ]] || die 'target is not a whole disk'
[[ "$(lsblk -dno SERIAL -- "$disk" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')" == "$expected_serial" ]] ||
  die 'disk serial does not match'
[[ "$(lsblk -dnro RO -- "$disk")" == 0 ]] || die 'disk is read-only'

lsblk -o PATH,TYPE,MODEL,SERIAL,SIZE,FSTYPE,UUID,MOUNTPOINTS -- "$disk"
mounts="$(lsblk -nr -o MOUNTPOINTS -- "$disk")" || die 'cannot inspect mounts'
[[ -z "${mounts//[[:space:]]/}" ]] || die 'disk or a descendant is mounted or used as swap'
uuids="$(lsblk -nr -o UUID -- "$disk")" || die 'cannot inspect filesystem UUIDs'
if [[ -n "$protected_uuid" ]] && grep -Fixq -- "$protected_uuid" <<< "$uuids"; then
  die 'target contains the protected filesystem'
fi
devices="$(lsblk -nr -o MAJ:MIN -- "$disk")" || die 'cannot inspect device mappings'
[[ -n "$devices" ]] || die 'no device mappings found'
while IFS= read -r device; do
  holders="/sys/dev/block/$device/holders"
  [[ -d "$holders" ]] || die "cannot inspect holders of $device"
  if compgen -G "$holders/*" >/dev/null; then
    die "active device mapping depends on $device"
  fi
done <<< "$devices"
[[ "$(realpath -e -- "$disk_id")" == "$disk" ]] || die 'disk mapping changed'
printf 'Verified %s (%s)\n' "$disk_id" "$expected_serial"
