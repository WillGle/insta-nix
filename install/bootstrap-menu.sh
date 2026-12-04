#!/usr/bin/env bash
# Local interactive entrypoint. All operations delegate to the existing installer.
set -uo pipefail

if [[ ! -t 0 || ! -t 1 ]]; then
  printf 'error: bootstrap menu requires an interactive terminal\n' >&2
  exit 2
fi
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
release=""
digest=""
disk=""
serial=""
verified=0

read_release() {
  release=""; digest=""
  verified=0
  disk=""; serial=""
  printf 'Release directory on separate storage: '
  IFS= read -r release || return 1
  printf 'Trusted SHA-256 of SHA256SUMS: '
  IFS= read -r digest || return 1
  if [[ "$release" != /* || ! "$digest" =~ ^[0-9a-f]{64}$ ]]; then
    printf 'Invalid release path or digest.\n' >&2
    release=""; digest=""
    return 1
  fi
}

select_disk() {
  local item resolved kind chosen model size disk_serial i approved_disk approved_serial manifest_hash inventory_hash entry expected_hash
  local -a disks=() serials=()
  disk=""; serial=""
  if (( verified != 1 )); then
    printf 'Verify the release files before choosing a disk.\n' >&2
    return 1
  fi
  manifest_hash="$(sha256sum -- "$release/SHA256SUMS" 2>/dev/null)" || return 1
  [[ "${manifest_hash%% *}" == "$digest" ]] || { verified=0; printf 'Release manifest changed.\n' >&2; return 1; }
  entry="$(awk '$2 == "inventory.json" || $2 == "*inventory.json" {print $1}' "$release/SHA256SUMS")"
  [[ "$entry" =~ ^[0-9a-f]{64}$ && -f "$release/inventory.json" ]] || { printf 'Release inventory is missing or ambiguous.\n' >&2; return 1; }
  inventory_hash="$(sha256sum -- "$release/inventory.json")" || return 1
  expected_hash="${inventory_hash%% *}"
  [[ "$entry" == "$expected_hash" ]] || { printf 'Release inventory changed.\n' >&2; return 1; }
  approved_disk="$(jq -er '.identity.osWholeDiskById | select(type == "string")' "$release/inventory.json")" || return 1
  approved_serial="$(jq -er '.identity.osSerial | select(type == "string" and length > 0)' "$release/inventory.json")" || return 1
  [[ "$approved_disk" =~ ^/dev/disk/by-id/[^/]+$ ]] || { printf 'Invalid approved disk identity.\n' >&2; return 1; }
  printf '\nDisk matching the verified release inventory (selection does not modify it):\n'
  for item in /dev/disk/by-id/*; do
    [[ "$item" == "$approved_disk" ]] || continue
    [[ -L "$item" && -b "$item" && "$item" != *-part[0-9]* ]] || continue
    resolved="$(realpath -e -- "$item" 2>/dev/null)" || continue
    kind="$(lsblk -dnro TYPE -- "$resolved" 2>/dev/null)" || continue
    [[ "$kind" == disk ]] || continue
    disk_serial="$(lsblk -dno SERIAL -- "$resolved" 2>/dev/null | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')" || continue
    [[ -n "$disk_serial" && "$disk_serial" == "$approved_serial" ]] || continue
    model="$(lsblk -dnro MODEL -- "$resolved" 2>/dev/null)" || model="?"
    size="$(lsblk -bdnro SIZE -- "$resolved" 2>/dev/null)" || size="?"
    disks+=("$item"); serials+=("$disk_serial")
    printf '  %d) %s | serial: %s | model: %s | bytes: %s\n' "${#disks[@]}" "$item" "$disk_serial" "$model" "$size"
  done
  if (( ${#disks[@]} == 0 )); then
    printf 'No whole disk matches the verified inventory identity and serial.\n' >&2
    return 1
  fi
  printf 'Choose disk number (0 cancels): '
  IFS= read -r chosen || return 1
  [[ "$chosen" =~ ^[0-9]+$ && ${#chosen} -le 6 ]] || { printf 'Invalid selection.\n' >&2; return 1; }
  i=$((10#$chosen))
  (( i > 0 && i <= ${#disks[@]} )) || return 1
  disk="${disks[i-1]}"; serial="${serials[i-1]}"
  printf 'Selected: %s (serial %s). Existing installer checks still apply.\n' "$disk" "$serial"
}

run_installer() {
  local mode="$1"
  if [[ -z "$release" || -z "$digest" ]]; then
    printf 'Select a release and trusted digest first.\n' >&2; return 1
  fi
  if [[ "$mode" == --check-bundle ]]; then
    verified=0
    disk=""; serial=""
    if bash "$script_dir/install-release.sh" "$release" "$digest" "$mode"; then
      verified=1
      return 0
    fi
    return 1
  fi
  if (( verified != 1 )); then
    printf 'Verify the release files before continuing.\n' >&2; return 1
  fi
  if [[ -z "$disk" || -z "$serial" ]]; then
    printf 'Select the approved disk first.\n' >&2; return 1
  fi
  if [[ "$mode" != --preflight && $EUID -ne 0 ]]; then
    printf 'This operation requires an authorized root console.\n' >&2; return 1
  fi
  printf 'Operation: %s | disk: %s | serial: %s\n' "$mode" "$disk" "$serial"
  bash "$script_dir/install-release.sh" "$release" "$digest" "$mode" "$disk" "$serial"
}

while :; do
  printf '\nInsta-Nix bootstrap\n'
  printf '  Release: %s\n  Disk: %s\n' "${release:-not selected}" "${disk:-not selected}"
  printf '  1) Select release and trusted digest\n  2) Verify release files\n  3) Select disk\n'
  printf '  4) Run disk preflight (read-only)\n  5) Prepare selected disk (erases data)\n'
  printf '  6) Install to already mounted filesystems\n  0) Exit\nChoice: '
  IFS= read -r choice || exit 0
  case "$choice" in
    1) read_release || true ;;
    2) run_installer --check-bundle || printf 'Release verification failed.\n' >&2 ;;
    3) select_disk || true ;;
    4) run_installer --preflight || printf 'Preflight failed.\n' >&2 ;;
    5) run_installer --prepare-disk || printf 'Disk preparation failed or was cancelled.\n' >&2 ;;
    6) run_installer --install-mounted || printf 'Installation failed.\n' >&2 ;;
    0) exit 0 ;;
    *) printf 'Invalid choice.\n' >&2 ;;
  esac
done
