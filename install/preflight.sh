#!/usr/bin/env bash
# Check an unmounted whole disk before making partition changes.  This script
# itself never mutates a disk.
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

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
inventory_script="${INSTA_NIX_INVENTORY_SCRIPT:-$script_dir/inventory.sh}"
inventory="${INSTA_NIX_INVENTORY:-}"
if [[ -n "$inventory" ]]; then
  bash "$inventory_script" verify-sidecar "$inventory"
fi

# Read-only inspection output. Safety checks are fail-closed in inventory.sh.
[[ -L "$disk_id" && -b "$disk_id" ]] || die "disk identity unavailable: $disk_id"
command -v udevadm >/dev/null 2>&1 || die 'missing utility: udevadm'
command -v realpath >/dev/null 2>&1 || die 'missing utility: realpath'
command -v lsblk >/dev/null 2>&1 || die 'missing utility: lsblk'
udevadm settle --timeout=10 || die 'udev did not settle'
disk="$(realpath -e -- "$disk_id" 2>/dev/null)" || die 'disk identity unavailable'
lsblk -o PATH,TYPE,MODEL,SERIAL,SIZE,FSTYPE,UUID,MOUNTPOINTS -- "$disk"

bash "$inventory_script" check-disk "$disk_id" "$expected_serial" "$protected_uuid" "$inventory"
if [[ -n "$inventory" ]]; then
  bash "$inventory_script" verify-vault "$inventory" "$disk" "$protected_uuid"
fi
if [[ -n "${INSTA_NIX_BUNDLE:-}" ]]; then
  bash "$inventory_script" check-staging "$inventory" "$INSTA_NIX_BUNDLE" "$disk"
fi
printf 'Verified %s (%s)\n' "$disk_id" "$expected_serial"
