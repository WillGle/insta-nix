#!/usr/bin/env bash
# Use a Restic repository outside the laptop. Restore is always staged.
set -euo pipefail

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

mode="${1:-}"
command -v restic >/dev/null || die 'restic is required'
[[ -n "${RESTIC_REPOSITORY:-}" && -f "${RESTIC_PASSWORD_FILE:-}" ]] ||
  die 'set RESTIC_REPOSITORY and RESTIC_PASSWORD_FILE'
case "$RESTIC_REPOSITORY" in
  /*|local:/*)
    repository="$(realpath -e -- "${RESTIC_REPOSITORY#local:}")"
    [[ "$repository" != /mnt/vault && "$repository" != /mnt/vault/* ]] ||
      die 'keep backup storage separate from Vault'
    [[ "$(stat -c %d /)" != "$(stat -c %d "$repository")" ]] ||
      die 'keep backup storage off the system filesystem'
    if mountpoint -q /mnt/vault; then
      [[ "$(stat -c %d /mnt/vault)" != "$(stat -c %d "$repository")" ]] ||
        die 'keep backup storage off the Vault filesystem'
    fi
    ;;
  sftp:*|rest:*|s3:*|b2:*|azure:*|gs:*|swift:*|rclone:*) ;;
  *) die "use an absolute backup path or a supported remote repository" ;;
esac

case "$mode" in
  backup)
    shift
    (( $# > 0 )) || die 'supply the source paths explicitly'
    for path; do
      [[ "$path" == /* && -e "$path" ]] || die "source is absent or not absolute: $path"
      case "$(realpath -e -- "$path")" in
        /mnt/vault | /mnt/vault/*) mountpoint -q /mnt/vault || die 'Vault is not mounted' ;;
      esac
    done
    exec restic backup -- "$@"
    ;;
  check)
    (( $# == 1 )) || die 'usage: data.sh check'
    exec restic check --read-data
    ;;
  restore)
    (( $# == 3 )) || die 'usage: data.sh restore SNAPSHOT_ID NEW_STAGING_DIRECTORY'
    [[ "$2" =~ ^[[:xdigit:]]{8,64}$ ]] || die 'supply an explicit snapshot ID'
    umask 077
    mkdir -- "$3" || die 'restore requires a new staging directory'
    exec restic restore --verify --target "$3" "$2"
    ;;
  *) die 'usage: data.sh {backup ABSOLUTE_PATH...|check|restore SNAPSHOT_ID NEW_STAGING_DIRECTORY}' ;;
esac
