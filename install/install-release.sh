#!/usr/bin/env bash
# Install a built release to manually mounted filesystems, or verify it after boot.
set -euo pipefail

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

bundle="${1:-}"
digest="${2:-}"
mode="${3:-}"
[[ "$digest" =~ ^[0-9a-f]{64}$ ]] || die 'supply the SHA-256 of SHA256SUMS from the trusted builder'
[[ ( "$mode" == --verify && $# -eq 3 ) || ( "$mode" == --check-bundle && $# -eq 3 ) || ( ( "$mode" == --install-mounted || "$mode" == --preflight || "$mode" == --repair-boot || "$mode" == --prepare-disk ) && $# -eq 5 ) ]] ||
  die 'usage: install-release.sh RELEASE_DIRECTORY SHA256 {--prepare-disk DISK_BY_ID SERIAL|--preflight DISK_BY_ID SERIAL|--install-mounted DISK_BY_ID SERIAL|--repair-boot DISK_BY_ID SERIAL|--verify|--check-bundle}'
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
bundle="$(realpath -e -- "$bundle" 2>/dev/null)" || die 'release directory unavailable'
cd -- "$bundle"
[[ -f SHA256SUMS ]] || die 'release manifest is missing'
manifest_size="$(stat -c %s -- SHA256SUMS)" || die 'cannot inspect release manifest'
[[ "$manifest_size" =~ ^[0-9]+$ ]] && (( manifest_size <= 65536 )) || die 'release manifest is too large'
# Keep the verified bytes in memory: later checks must not reopen a manifest
# that another process could replace after the independent digest check.
manifest="$(cat -- SHA256SUMS && printf '\001')" || die 'cannot read release manifest'
manifest="${manifest%$'\001'}"
manifest_hash="$(printf '%s' "$manifest" | sha256sum)"
[[ "${manifest_hash%% *}" == "$digest" ]] || die 'release manifest digest mismatch'

check_release_metadata() {
  local line
  line="$(awk '$2 == "release" { print }' <<< "$manifest")"
  [[ "$line" =~ ^[0-9a-f]{64}\ \ release$ ]] || die 'invalid release manifest'
  printf '%s\n' "$line" | sha256sum --check --status || die 'release metadata checksum mismatch'
}
check_release_metadata

# The richer contract is explicitly versioned and authenticated by SHA256SUMS.
# Legacy three-entry releases without inventory.json remain accepted where
# hardware inventory is not required; --prepare-disk is D01 and requires it.
inventory=""
inventory_line="$(awk '$2 == "inventory.json" || $2 == "*inventory.json" {print}' <<< "$manifest")"
if [[ -e inventory.json || -n "$inventory_line" ]]; then
  [[ -f inventory.json && "$inventory_line" =~ ^[0-9a-f]{64}[[:space:]][[:space:]*]inventory[.]json$ ]] ||
    die 'inventory sidecar is missing or not uniquely authenticated by SHA256SUMS'
  printf '%s\n' "$inventory_line" | sha256sum --check --status ||
    die 'release inventory checksum mismatch'
  inventory="$bundle/inventory.json"
  bash "$script_dir/inventory.sh" verify-sidecar "$inventory"
fi

check_manifest_membership() {
  local line name
  local -A seen=()
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" =~ ^[0-9a-f]{64}\ \ (closure[.]nar|source[.]bundle|release|inventory[.]json)$ ]] ||
      die 'release manifest contains an invalid entry'
    name="${line:66}"
    [[ -z "${seen[$name]:-}" ]] || die 'release manifest contains duplicate entries'
    seen[$name]=1
  done < <(printf '%s' "$manifest")
  for name in closure.nar source.bundle release; do
    [[ -n "${seen[$name]:-}" ]] || die "release manifest is missing $name"
  done
  if [[ -n "$inventory" ]]; then
    [[ -n "${seen[inventory.json]:-}" ]] || die 'release manifest is missing inventory.json'
  elif [[ -n "${seen[inventory.json]:-}" ]]; then
    die 'release inventory is missing'
  fi
}

if [[ "$mode" == --check-bundle || "$mode" == --prepare-disk || "$mode" == --install-mounted ]]; then
  check_manifest_membership
fi

if [[ "$mode" == --check-bundle ]]; then
  printf '%s' "$manifest" | sha256sum --check --strict -
  exit $?
fi
mapfile -t metadata < release
[[ "${#metadata[@]}" -eq 6 ]] || die 'invalid release metadata'
revision="${metadata[0]}"
system="${metadata[2]}"
[[ "$revision" =~ ^[0-9a-f]{40}$ && "$system" =~ ^/nix/store/[a-z0-9]{32}-nixos-system-[^[:space:]/]+$ ]] ||
  die 'invalid release commit or system path'

# Verify release hardware bindings against selected inventory where present.
if [[ -n "$inventory" ]]; then
  [[ "${metadata[3]}" == "$(jq -er '.inventory.rootFs.device' "$inventory")" &&
     "${metadata[4]}" == "$(jq -er '.inventory.esp.device' "$inventory")" &&
     "${metadata[5]}" == "$(jq -er '.inventory.vault.device' "$inventory")" ]] ||
    die 'release hardware bindings differ from inventory'
  [[ "$(jq -er '.inventory.architecture' "$inventory")" == x86_64-linux ]] || die 'unsupported inventory architecture'
fi

check_mount() {
  local mountpoint="$1" binding="$2" expected actual
  [[ "$binding" =~ ^/dev/disk/by-(uuid|partuuid)/[[:xdigit:]-]+$ && -b "$binding" ]] ||
    die "expected device is unavailable for $mountpoint: $binding"
  expected="$(lsblk -dnro MAJ:MIN -- "$binding")"
  actual="$(findmnt -nro MAJ:MIN --mountpoint "$mountpoint")" ||
    die "$mountpoint is not mounted"
  [[ -n "$expected" && "$expected" == "$actual" ]] ||
    die "$mountpoint is not mounted from $binding"
}

if [[ "$mode" == --verify ]]; then
  [[ "$(readlink -f /run/booted-system)" == "$system" ]] || die 'unexpected booted closure'
  check_mount / "${metadata[3]}"
  check_mount /boot "${metadata[4]}"
  if [[ "${metadata[5]}" != - ]]; then
    check_mount /mnt/vault "${metadata[5]}"
  fi
  systemctl is-active --quiet sshd.socket sshd.service || die 'SSH is inactive'
  printf 'Verified booted release %s.\n' "$revision"
  exit 0
fi

if [[ "$mode" == --preflight || "$mode" == --prepare-disk ]]; then
  [[ "$4" =~ ^/dev/disk/by-id/[^/]+$ ]] || die "specify a whole-disk /dev/disk/by-id/ path"
  [[ -n "$5" ]] || die 'expected serial is required'
fi

if [[ "$mode" == --preflight || "$mode" == --prepare-disk ]]; then
  [[ -d /sys/firmware/efi && -e /etc/NIXOS && "$(findmnt -nro FSTYPE --mountpoint /iso)" == iso9660 ]] ||
    die "boot the UEFI NixOS Live ISO"
else
  if ! [[ -d /sys/firmware/efi && -e /etc/NIXOS ]] ||
     ! [[ "$(findmnt -nro FSTYPE --mountpoint /iso)" == iso9660 ]] ||
     ! command -v nixos-install >/dev/null; then
    die "boot the UEFI NixOS Live ISO"
  fi
fi

if [[ "$mode" == --preflight ]]; then
  command -v jq >/dev/null 2>&1 || die 'jq is required for safe inventory checks'
  ip -br address
  ip route
  available_kib="$(awk '/^MemAvailable:/ { print $2 }' /proc/meminfo)"
  if [[ ! "$available_kib" =~ ^[0-9]+$ ]] || ! (( available_kib >= 262144 )); then
    die "at least 256 MiB of available RAM is required"
  fi
  printf "Available RAM: %s KiB\n" "$available_kib"
  df -h / "$PWD"
  df -i / "$PWD"
  protected_uuid=""
  if [[ "${metadata[5]}" != - ]]; then
    [[ "${metadata[5]}" =~ ^/dev/disk/by-uuid/[[:xdigit:]-]+$ ]] || die "invalid Vault binding"
    protected_uuid="${metadata[5]##*/}"
  fi
  if [[ -n "$inventory" ]]; then
    export INSTA_NIX_INVENTORY="$inventory"
    export INSTA_NIX_BUNDLE="$bundle"
    bash "$script_dir/inventory.sh" verify-vault "$inventory" "$4" "$protected_uuid"
  fi
  exec bash "$script_dir/preflight.sh" "$4" "$5" "$protected_uuid"
fi

if [[ "$mode" == --prepare-disk ]]; then
  (( EUID == 0 )) || die 'run as root from a NixOS Live ISO'
  [[ -n "$inventory" ]] || die 'D01 --prepare-disk requires an authenticated inventory.json sidecar'
  [[ "${metadata[5]}" != - ]] || die 'D01 --prepare-disk requires a protected Vault'
  printf '%s' "$manifest" | sha256sum --check --strict -
  command -v jq >/dev/null 2>&1 || die 'jq is required for safe inventory checks'
  protected_uuid="${metadata[5]##*/}"
  [[ "$protected_uuid" =~ ^[[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12}$ ]] ||
    die "invalid Vault binding"
  [[ "$(tr '[:upper:]' '[:lower:]' <<< "$protected_uuid")" == "$(jq -er '.identity.vaultFsUuid' "$inventory" | tr '[:upper:]' '[:lower:]')" ]] ||
    die 'protected Vault UUID differs from inventory'
  disk_id="$4"
  serial="$5"
  [[ "$disk_id" =~ ^/dev/disk/by-id/[^/]+$ && -b "$disk_id" ]] || die "target disk is unavailable"
  [[ "$(jq -er '.identity.osSerial' "$inventory")" == "$serial" ]] || die 'serial does not match inventory'
  canonical_disk="$(realpath -e -- "$disk_id" 2>/dev/null)" || die 'target disk is unavailable'
  [[ "$disk_id" == "$(jq -er '.identity.osWholeDiskById' "$inventory")" &&
     "$canonical_disk" == "$(realpath -e -- "$(jq -er '.identity.osWholeDiskById' "$inventory")" 2>/dev/null)" ]] ||
    die 'target disk differs from inventory'
  bash "$script_dir/inventory.sh" check-staging "$inventory" "$bundle" "$canonical_disk"
  bash "$script_dir/inventory.sh" verify-vault "$inventory" "$canonical_disk" "$protected_uuid"
  required="$(( $(stat -c %s closure.nar) + 512 * 1024 * 1024 ))"
  capacity="$(lsblk -bdnro SIZE -- "$canonical_disk")"
  if [[ ! "$capacity" =~ ^[0-9]+$ ]] || ! (( capacity > required )); then
    die "target disk cannot fit the release and EFI partition"
  fi
  # provision-disk performs a fresh check immediately before sfdisk and before
  # each filesystem mutation. Serial confirmation is retained by that script.
  INSTA_NIX_INVENTORY="$inventory" \
  INSTA_NIX_BUNDLE="$bundle" \
    exec bash "$script_dir/provision-disk.sh" "$disk_id" "$serial" "$protected_uuid" "${metadata[3]}" "${metadata[4]}"
fi

(( EUID == 0 )) || die 'run as root from a NixOS Live ISO'
disk_id="$4"
serial="$5"
[[ "$disk_id" =~ ^/dev/disk/by-id/[^/]+$ && -n "$serial" ]] ||
  die "supply the target disk by-id and expected serial"
exec 9>/run/insta-nix-install.lock
flock -n 9 || die "another Insta-Nix install is running"
for path in /mnt /mnt/boot /mnt/etc /mnt/nix /mnt/nix/store /mnt/nix/var /mnt/etc/nixos; do
  [[ ! -L "$path" ]] || die "symlink at target: $path"
done

command -v jq >/dev/null 2>&1 || die 'jq is required for safe inventory checks'
canonical_disk="$(realpath -e -- "$disk_id" 2>/dev/null)" || die 'target disk unavailable'
[[ "$(lsblk -dnro TYPE -- "$canonical_disk" 2>/dev/null)" == disk ]] || die 'target is not a whole disk'
bash "$script_dir/inventory.sh" check-staging "$inventory" "$bundle" "$canonical_disk"

protected_uuid=""
if [[ "${metadata[5]}" != - ]]; then
  [[ "${metadata[5]}" =~ ^/dev/disk/by-uuid/[[:xdigit:]-]+$ ]] || die "invalid Vault binding"
  protected_uuid="${metadata[5]##*/}"
fi

check_target() {
  local root_parent boot_parent mounts disk
  [[ -L "$disk_id" && -b "$disk_id" ]] || die "target by-id device unavailable"
  disk="$(realpath -e -- "$disk_id" 2>/dev/null)" || die 'cannot inspect target'
  [[ "$disk" == "$canonical_disk" ]] || die 'target disk mapping changed'
  bash "$script_dir/inventory.sh" check-mounted-disk "$disk_id" "$serial" "$protected_uuid" "$inventory"
  if [[ -n "$inventory" ]]; then
    bash "$script_dir/inventory.sh" verify-vault "$inventory" "$disk" "$protected_uuid"
  fi
  check_mount /mnt "${metadata[3]}"
  check_mount /mnt/boot "${metadata[4]}"
  if [[ "${metadata[5]}" != - ]]; then
    check_mount /mnt/vault "${metadata[5]}"
  fi
  [[ "$(findmnt -nro FSROOT --mountpoint /mnt)" == / &&
     "$(findmnt -nro FSROOT --mountpoint /mnt/boot)" == / ]] ||
    die "mount each filesystem at its root"
  root_parent="$(lsblk -dnro PKNAME -- "${metadata[3]}" 2>/dev/null)"
  boot_parent="$(lsblk -dnro PKNAME -- "${metadata[4]}" 2>/dev/null)"
  [[ -n "$root_parent" && "$root_parent" == "$boot_parent" && "$root_parent" == "${disk##*/}" && "${metadata[3]}" != "${metadata[4]}" ]] ||
    die 'root and ESP must be distinct partitions on the same disk'
  mounts="$(findmnt -Rnr -o TARGET --mountpoint /mnt)"
  if [[ "${metadata[5]}" == - ]]; then
    [[ "$mounts" == $'/mnt\n/mnt/boot' ]] || die 'unexpected extra mount under /mnt'
  else
    # Protected Vault may be mounted only at its required location; no other
    # mounted descendants are accepted.
    expected_mounts=$'/mnt\n/mnt/boot'
    if findmnt -nro TARGET --mountpoint /mnt/vault | grep -q .; then
      expected_mounts="$expected_mounts"$'\n/mnt/vault'
    fi
    sorted="$(sort <<< "$mounts")"
    expected_sorted="$(sort <<< "$expected_mounts")"
    [[ "$sorted" == "$expected_sorted" ]] || die 'unexpected extra mount under /mnt'
  fi
  [[ "$(realpath -e -- "$disk_id" 2>/dev/null)" == "$disk" ]] || die 'disk mapping changed'
}

check_target
if [[ "$mode" == --repair-boot ]]; then
  nix-store --store /mnt --query --requisites "$system" >/dev/null
  check_target
  nixos-install --root /mnt --system "$system" --option substitute false --no-channel-copy --no-root-passwd
  exit 0
fi

printf '%s' "$manifest" | sha256sum --check --strict -
if [[ -e /mnt/etc/nixos ]]; then
  [[ "$(git -C /mnt/etc/nixos rev-parse HEAD)" == "$revision" &&
     -z "$(git -C /mnt/etc/nixos status --porcelain)" ]] ||
    die 'existing /mnt/etc/nixos differs from the release'
fi
free="$(df -B1 --output=avail /mnt | tail -1)"
size="$(stat -c %s closure.nar)"
inodes="$(df --output=iavail /mnt | tail -1)"
(( inodes > 0 )) || die 'target filesystem has no free inodes'
check_target
(( free > size )) || die 'insufficient space on target for the exported closure'

# Write into the target store to avoid filling the Live ISO writable overlay.
check_target
nix-store --store /mnt --import < closure.nar >/dev/null
nix-store --store /mnt --query --requisites "$system" >/dev/null
check_target
if [[ ! -e /mnt/etc/nixos ]]; then
  check_target
  mkdir -p /mnt/etc
  check_target
  checkout="$(mktemp -d /mnt/etc/.insta-nix.XXXXXX)"
  trap 'find "$checkout" -depth -delete' EXIT
  check_target
  git clone --no-checkout -- "$PWD/source.bundle" "$checkout"
  check_target
  git -C "$checkout" checkout --detach "$revision"
  check_target
  git -C "$checkout" remote remove origin
  check_target
  mv -T -- "$checkout" /mnt/etc/nixos
  trap - EXIT
fi
check_target
nixos-install --root /mnt --system "$system" --option substitute false --no-channel-copy --no-root-passwd
printf 'Installed %s. Reboot from the console then run --verify over SSH.\n' "$revision"
