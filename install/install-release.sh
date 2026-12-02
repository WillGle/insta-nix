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
cd -- "$bundle"
printf '%s  SHA256SUMS\n' "$digest" | sha256sum --check --status ||
  die 'release manifest digest mismatch'

check_release_metadata() {
  local line
  line="$(awk '$2 == "release" { print }' SHA256SUMS)"
  [[ "$line" =~ ^[0-9a-f]{64}\ \ release$ ]] || die 'invalid release manifest'
  printf '%s\n' "$line" | sha256sum --check --status || die 'release metadata checksum mismatch'
}
check_release_metadata
if [[ "$mode" == --check-bundle ]]; then
  exec sha256sum --check --strict SHA256SUMS
fi
mapfile -t metadata < release
[[ "${#metadata[@]}" -eq 6 ]] || die 'invalid release metadata'
revision="${metadata[0]}"
system="${metadata[2]}"
[[ "$revision" =~ ^[0-9a-f]{40}$ && "$system" =~ ^/nix/store/[a-z0-9]{32}-nixos-system-[^[:space:]/]+$ ]] ||
  die 'invalid release commit or system path'

if [[ "$mode" == --preflight || "$mode" == --prepare-disk ]]; then
  [[ "$4" =~ ^/dev/disk/by-id/[^/]+$ ]] || die "specify a whole-disk /dev/disk/by-id/ path"
  [[ -d /sys/firmware/efi && -e /etc/NIXOS && "$(findmnt -nro FSTYPE --mountpoint /iso)" == iso9660 ]] ||
    die "boot the UEFI NixOS Live ISO"
  ip -br address
  ip route
  available_kib="$(awk '/^MemAvailable:/ { print $2 }' /proc/meminfo)"
  [[ "$available_kib" =~ ^[0-9]+$ ]] && (( available_kib >= 262144 )) ||
    die "at least 256 MiB of available RAM is required"
  printf "Available RAM: %s KiB\n" "$available_kib"
  df -h / "$PWD"
  df -i / "$PWD"
  protected_uuid=""
  if [[ "${metadata[5]}" != - ]]; then
    [[ "${metadata[5]}" =~ ^/dev/disk/by-uuid/[[:xdigit:]-]+$ ]] || die "invalid Vault binding"
    protected_uuid="${metadata[5]##*/}"
  fi
  if [[ "$mode" == --prepare-disk ]]; then
    sha256sum --check --strict SHA256SUMS
    [[ -b "$4" ]] || die "target disk is unavailable"
    required="$(( $(stat -c %s closure.nar) + 512 * 1024 * 1024 ))"
    capacity="$(lsblk -bdnro SIZE -- "$4")"
    [[ "$capacity" =~ ^[0-9]+$ ]] && (( capacity > required )) ||
      die "target disk cannot fit the release and EFI partition"
    exec bash "$script_dir/provision-disk.sh" "$4" "$5" "$protected_uuid" "${metadata[3]}" "${metadata[4]}"
  fi
  exec bash "$script_dir/preflight.sh" "$4" "$5" "$protected_uuid"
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

(( EUID == 0 )) || die 'run as root from a NixOS Live ISO'
[[ -d /sys/firmware/efi && -e /etc/NIXOS ]] &&
  [[ "$(findmnt -nro FSTYPE --mountpoint /iso)" == iso9660 ]] && command -v nixos-install >/dev/null ||
  die 'boot the UEFI NixOS Live ISO'
disk_id="$4"
serial="$5"
[[ "$disk_id" =~ ^/dev/disk/by-id/[^/]+$ && -n "$serial" ]] ||
  die "supply the target disk by-id and expected serial"
exec 9>/run/insta-nix-install.lock
flock -n 9 || die "another Insta-Nix install is running"
for path in /mnt /mnt/boot /mnt/etc /mnt/nix /mnt/nix/store /mnt/nix/var /mnt/etc/nixos; do
  [[ ! -L "$path" ]] || die "symlink at target: $path"
done

check_target() {
  local root_parent boot_parent mounts disk
  [[ -L "$disk_id" && -b "$disk_id" ]] || die "target by-id device unavailable"
  disk="$(realpath -e -- "$disk_id")"
  [[ "$(lsblk -dnro TYPE -- "$disk")" == disk &&
     "$(lsblk -dno SERIAL -- "$disk" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')" == "$serial" ]] ||
    die "mounted target disk serial does not match"
  check_mount /mnt "${metadata[3]}"
  check_mount /mnt/boot "${metadata[4]}"
  if [[ "${metadata[5]}" != - ]]; then
    local uuids protected_uuid="${metadata[5]##*/}"
    uuids="$(lsblk -nr -o UUID -- "$disk")"
    if grep -Fixq -- "$protected_uuid" <<< "$uuids"; then
      die "target contains the protected Vault filesystem"
    fi
  fi
  [[ "$(findmnt -nro FSROOT --mountpoint /mnt)" == / &&
     "$(findmnt -nro FSROOT --mountpoint /mnt/boot)" == / ]] ||
    die "mount each filesystem at its root"
  root_parent="$(lsblk -dnro PKNAME -- "${metadata[3]}")"
  boot_parent="$(lsblk -dnro PKNAME -- "${metadata[4]}")"
  [[ -n "$root_parent" && "$root_parent" == "$boot_parent" && "$root_parent" == "${disk##*/}" && "${metadata[3]}" != "${metadata[4]}" ]] ||
    die 'root and ESP must be distinct partitions on the same disk'
  mounts="$(findmnt -Rnr -o TARGET --mountpoint /mnt)"
  [[ "$mounts" == $'/mnt\n/mnt/boot' ]] || die 'unexpected extra mount under /mnt'
}
check_target
if [[ "$mode" == --repair-boot ]]; then
  nix-store --store /mnt --query --requisites "$system" >/dev/null
  exec nixos-install --root /mnt --system "$system" --option substitute false --no-channel-copy --no-root-passwd
fi
sha256sum --check --strict SHA256SUMS
if [[ -e /mnt/etc/nixos ]]; then
  [[ "$(git -C /mnt/etc/nixos rev-parse HEAD)" == "$revision" &&
     -z "$(git -C /mnt/etc/nixos status --porcelain)" ]] ||
    die 'existing /mnt/etc/nixos differs from the release'
fi
free="$(df -B1 --output=avail /mnt | tail -1)"
size="$(stat -c %s closure.nar)"
inodes="$(df --output=iavail /mnt | tail -1)"
(( inodes > 0 )) || die "target filesystem has no free inodes"
check_target
(( free > size )) || die 'insufficient space on target for the exported closure'

# Write into the target store to avoid filling the Live ISO writable overlay.
nix-store --store /mnt --import < closure.nar >/dev/null
nix-store --store /mnt --query --requisites "$system" >/dev/null
check_target
if [[ ! -e /mnt/etc/nixos ]]; then
  mkdir -p /mnt/etc
  checkout="$(mktemp -d /mnt/etc/.insta-nix.XXXXXX)"
  trap 'find "$checkout" -depth -delete' EXIT
  git clone --no-checkout -- "$PWD/source.bundle" "$checkout"
  git -C "$checkout" checkout --detach "$revision"
  git -C "$checkout" remote remove origin
  mv -T -- "$checkout" /mnt/etc/nixos
  trap - EXIT
fi
nixos-install --root /mnt --system "$system" --option substitute false --no-channel-copy --no-root-passwd
printf 'Installed %s. Reboot from the console then run --verify over SSH.\n' "$revision"
