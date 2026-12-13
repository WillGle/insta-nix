#!/usr/bin/env bash
# Install a selected host on one UEFI disk.
#
# The disk gets a new GPT layout: a 512 MiB FAT32 ESP (label ESP) and an ext4
# root (label nixos) with the rest of the disk. Both are formatted. No swap.
# All old data is lost. There is no undo.
#
# The script refuses mounted disks, partitions, and the live USB. It asks you
# to type ERASE <serial>. After that, it partitions, formats, and installs
# without asking again.
#
# Minimal is console-first. SSH on port 2222 works after adding a public key to
# hosts/laptop/ssh-keys.nix.
#
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/WillGle/insta-nix/main/scripts/install-minimal.sh \
#     | sudo bash -s -- /dev/nvme0n1
#   sudo ./scripts/install-minimal.sh /dev/nvme0n1
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: install-minimal.sh [--host minimal|workspace|personal] DISK

WARNING: This wipes DISK.
- Deletes all partitions and data on the disk.
- Creates a 512 MiB FAT32 ESP (label ESP).
- Creates an ext4 root with the rest of the disk (label nixos).
- Formats both. No swap. No undo.
- Asks you to type ERASE <serial>. After that, it partitions, formats, and
  installs without asking again.

DISK must be a whole disk, such as /dev/nvme0n1 or /dev/disk/by-id/....
The script refuses mounted disks, partitions, and the live USB.

Hosts:
  minimal    Console and SSH (default).
  workspace  Sway, Foot, Neovim, tmux, Zsh, and fzf on first boot.
  personal  Workspace plus Will's personal apps and services.

Environment:
  INSTA_NIX_REPO  repository URL to clone when not run from a checkout
  INSTA_NIX_DIR   clone directory (default: /tmp/insta-nix)
  INSTA_NIX_REF   optional branch, tag, or commit to check out
  INSTA_NIX_SSH_KEY  optional SSH public key for user will (port 2222)
EOF
}

die() {
  printf 'install-minimal: %s\n' "$*" >&2
  exit 2
}

host=minimal
case "${1:-}" in
  -h | --help)
    usage
    exit 0
    ;;
  --host)
    [[ $# -ge 2 ]] || die '--host requires a name'
    host="$2"
    shift 2
    ;;
esac

case "$host" in
  minimal|workspace|personal) ;;
  *) die "unsupported host: $host" ;;
esac

[[ $# -eq 1 ]] || {
  usage >&2
  exit 2
}
[[ $EUID -eq 0 ]] || die 'run as root'
[[ -d /sys/firmware/efi ]] || die 'UEFI boot is required'

for command in git lsblk sfdisk mkfs.ext4 mkfs.fat mount udevadm realpath mountpoint nixos-generate-config nixos-install nixos-enter; do
  command -v "$command" >/dev/null 2>&1 || die "missing command: $command"
done

if mountpoint -q /mnt || mountpoint -q /mnt/boot; then
  die '/mnt or /mnt/boot is already mounted'
fi
# The script may be streamed over stdin. Keep prompts attached to the console.
exec 3<>/dev/tty || die 'an interactive terminal is required'

target="$1"
[[ -b "$target" ]] || die "target is not a block device: $target"
disk="$(realpath -e -- "$target")"
[[ "$(lsblk -dnro TYPE -- "$disk")" == "disk" ]] || die 'target must be a whole disk, not a partition'

serial="$(lsblk -dnro SERIAL -- "$disk" | tr -d '[:space:]')"
[[ -n "$serial" ]] || die 'target disk has no SERIAL; refusing to erase'

if lsblk -nrpo MOUNTPOINTS -- "$disk" | grep -qv '^$'; then
  die 'target disk or one of its partitions is mounted'
fi

live_source="$(findmnt -no SOURCE /run/iso 2>/dev/null || findmnt -no SOURCE /iso 2>/dev/null || true)"
if [[ -n "$live_source" ]]; then
  live_disk="/dev/$(lsblk -no PKNAME -- "$live_source" | head -n1)"
  [[ "$disk" != "$live_disk" ]] || die 'target is the live USB'
fi

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" 2>/dev/null && pwd -P || true)"
if [[ -n "$script_dir" && -f "$script_dir/../flake.nix" && -d "$script_dir/../hosts/minimal" ]]; then
  repo="$(cd -- "$script_dir/.." && pwd -P)"
else
  repo="${INSTA_NIX_DIR:-/tmp/insta-nix}"
  if [[ ! -f "$repo/flake.nix" ]]; then
    git clone --depth 1 "${INSTA_NIX_REPO:-https://github.com/WillGle/insta-nix}" "$repo"
  fi
  if [[ -n "${INSTA_NIX_REF:-}" ]]; then
    git -C "$repo" fetch --depth 1 origin "$INSTA_NIX_REF"
    git -C "$repo" checkout --detach FETCH_HEAD
  fi
fi
[[ -f "$repo/hosts/$host/default.nix" ]] || die "$host host is missing from $repo"
[[ -f "$repo/hosts/minimal/hardware.nix" ]] || die "install hardware module is missing from $repo"

if [[ -n "${INSTA_NIX_SSH_KEY:-}" ]]; then
  key="${INSTA_NIX_SSH_KEY//$'\n'/}"
  [[ "$key" =~ ^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp[0-9]+)[[:space:]]+[A-Za-z0-9+/=]+ ]] ||
    die 'INSTA_NIX_SSH_KEY is not an SSH public key'
  [[ "$key" != *'"'* && "$key" != *'\'* ]] || die 'SSH key contains unsupported characters'
  printf '[\n  "%s"\n]\n' "$key" >"$repo/hosts/laptop/ssh-keys.nix"
fi

printf 'Target disk: %s\n' "$disk"
lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS,MODEL,SERIAL "$disk"
printf 'Install host: %s\n' "$host"
printf '\nWARNING: this wipes the whole disk %s (serial %s).\n' "$disk" "$serial"
printf 'New layout: 512 MiB FAT32 ESP (label ESP) + ext4 root (label nixos).\n'
printf 'Both are formatted. No swap. All old data is lost. No undo.\n'
printf 'Type ERASE %s to continue: ' "$serial"
read -r answer <&3
[[ "$answer" == "ERASE $serial" ]] || die 'confirmation did not match'

sfdisk --wipe always --wipe-partitions always -- "$disk" <<'EOF'
label: gpt
size=512MiB, type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B, name="ESP"
type=0FC63DAF-8483-4772-8E79-3D69D8477DE4, name="root"
EOF
udevadm settle --timeout=15

esp="$(lsblk -nro PATH,PARTN -- "$disk" | awk '$2 == 1 { print $1; exit }')"
root="$(lsblk -nro PATH,PARTN -- "$disk" | awk '$2 == 2 { print $1; exit }')"
[[ -b "$esp" && -b "$root" ]] || die 'cannot identify the new partitions'
[[ "$(lsblk -dnro PKNAME -- "$esp")" == "${disk##*/}" ]] || die 'ESP does not belong to the target'
[[ "$(lsblk -dnro PKNAME -- "$root")" == "${disk##*/}" ]] || die 'root does not belong to the target'

mkfs.fat -F 32 -n ESP "$esp"
mkfs.ext4 -F -L nixos "$root"

mount "$root" /mnt
mkdir -p /mnt/boot
mount "$esp" /mnt/boot

nixos-generate-config --root /mnt
cp /mnt/etc/nixos/hardware-configuration.nix "$repo/hosts/minimal/hardware.nix"

printf 'Installing host %s.\n' "$host"
nixos-install --flake "path:$repo#$host" --root /mnt <&3

mkdir -p /mnt/etc/nixos
cp -a "$repo/." /mnt/etc/nixos/

printf 'Set the password for will before rebooting.\n'
nixos-enter --root /mnt -c 'passwd will' <&3 ||
  die "system installed, but setting the password failed. Retry: nixos-enter --root /mnt -c 'passwd will'"

printf '\nInstalled %s on %s. Reboot and remove the live USB.\n' "$host" "$disk"
if [[ "$host" == minimal ]]; then
  printf 'To add the shared workspace after first boot:\n'
  printf '  sudo nixos-rebuild switch --flake path:/etc/nixos#workspace\n'
fi
