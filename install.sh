#!/usr/bin/env bash
# Entry point for installing a prebuilt release from the NixOS Live ISO.
set -euo pipefail

usage() {
  printf '%s\n' 'Usage: install.sh RELEASE_DIRECTORY MANIFEST_SHA256 --install-mounted DISK_BY_ID SERIAL'
  printf '%s\n' '       install.sh --menu'
  printf '%s\n' '       install.sh RELEASE_DIRECTORY MANIFEST_SHA256 --verify'
  printf '%s\n' '       install.sh RELEASE_DIRECTORY MANIFEST_SHA256 --check-bundle'
  printf '%s\n' '       install.sh RELEASE_DIRECTORY MANIFEST_SHA256 --preflight DISK_BY_ID SERIAL'
  printf '%s\n' '       install.sh RELEASE_DIRECTORY MANIFEST_SHA256 --prepare-disk DISK_BY_ID SERIAL'
  printf '%s\n' '       install.sh RELEASE_DIRECTORY MANIFEST_SHA256 --repair-boot DISK_BY_ID SERIAL'
  printf '%s\n' 'See docs/guides/INSTALL.md for preparation and partitioning.'
}

case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  --menu)
    [[ $# -eq 1 ]] || { printf 'error: --menu takes no arguments\n' >&2; exit 2; }
    exec bash "$(dirname -- "${BASH_SOURCE[0]}")/install/bootstrap-menu.sh"
    ;;
  "") usage; exit 2 ;;
  -*) printf 'error: unknown argument: %s\n' "$1" >&2; exit 1 ;;
esac

exec bash "$(dirname -- "${BASH_SOURCE[0]}")/install/install-release.sh" "$@"
