#!/usr/bin/env bash
# Build and export a release on a machine with a persistent Nix store.
set -euo pipefail
umask 077

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

revision="${1:-}"
host="${2:-}"
[[ "$revision" =~ ^[0-9a-f]{40}$ ]] || die 'specify a full Git commit SHA'
[[ "$host" =~ ^[a-zA-Z0-9][a-zA-Z0-9_-]*$ && $# -eq 3 ]] ||
  die 'usage: prepare-release.sh COMMIT HOST OUTPUT_DIRECTORY'

output="$(realpath -m -- "$3")"
repo="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd -- "$repo"
[[ "$(git rev-parse HEAD)" == "$revision" ]] ||
  die 'check out the requested revision first'
[[ -z "$(git status --porcelain)" ]] || die 'release requires a clean checkout'
git cat-file -e "$revision:flake.lock" || die 'revision has no flake.lock'
mkdir -- "$output" || die 'release directory must be new'

nix=(nix --extra-experimental-features 'nix-command flakes')
config="git+file://$repo?rev=$revision#nixosConfigurations.$host.config"
devices="$("${nix[@]}" eval --raw --no-update-lock-file --no-write-lock-file "$config.fileSystems" --apply '
  fs: builtins.concatStringsSep "\n" [
    fs."/".device
    fs."/boot".device
    (if fs ? "/mnt/vault" then fs."/mnt/vault".device else "-")
  ]
')"
mapfile -t mounts <<< "$devices"
[[ "${mounts[0]}" =~ ^/dev/disk/by-(uuid|partuuid)/[[:xdigit:]-]+$ &&
   "${mounts[1]}" =~ ^/dev/disk/by-(uuid|partuuid)/[[:xdigit:]-]+$ ]] ||
  die 'release requires stable UUID or PARTUUID bindings for root and boot'
[[ "${mounts[2]}" == - || "${mounts[2]}" =~ ^/dev/disk/by-uuid/[[:xdigit:]-]+$ ]] ||
  die 'release requires a filesystem UUID for Vault'
ssh="$("${nix[@]}" eval --json --no-update-lock-file --no-write-lock-file "$config" --apply '
  c: c.services.openssh.enable
    && c.users.users.${c.primaryUser.username}.openssh.authorizedKeys.keys != []
')"
[[ "$ssh" == true ]] || die 'enable SSH and declare an authorized public key for the primary user'

system="$("${nix[@]}" build --print-out-paths --no-update-lock-file --no-write-lock-file \
  --out-link "$output/.build-root" "$config.system.build.toplevel")"
[[ "$system" =~ ^/nix/store/[a-z0-9]{32}-nixos-system-[^[:space:]/]+$ ]] ||
  die 'unexpected system store path'
closure="$(nix-store --query --requisites "$system")"
mapfile -t paths <<< "$closure"
nix-store --export "${paths[@]}" > "$output/closure.nar"
unlink "$output/.build-root"
git bundle create "$output/source.bundle" HEAD
[[ "$(git bundle list-heads "$output/source.bundle" HEAD)" == "$revision HEAD" ]] ||
  die "checkout changed during release preparation"
printf '%s\n' "$revision" "$host" "$system" "${mounts[@]}" > "$output/release"
(
  cd -- "$output"
  sha256sum closure.nar source.bundle release > .SHA256SUMS.new
  mv -- .SHA256SUMS.new SHA256SUMS
  sha256sum SHA256SUMS
)
