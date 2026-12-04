#!/usr/bin/env bash
# C04 scheduled, explicit-ID, staged restore drill. Never restores into live data.
set -euo pipefail

data="${INSTA_NIX_DATA:-}"
[[ -n "$data" && -x "$data" ]] || data=insta-nix-data
backup_status="${INSTA_NIX_BACKUP_STATUS:-/var/lib/insta-nix/backup/status.json}"
check_status="${INSTA_NIX_BACKUP_CHECK_STATUS:-/var/lib/insta-nix/backup/check-status.json}"
staging_root="${INSTA_NIX_RESTORE_DRILL_STAGING_ROOT:-/var/lib/insta-nix/restore-drills}"
repository_id="${INSTA_NIX_BACKUP_REPOSITORY_ID:-}"

die() { printf 'restore-drill: %s\n' "$*" >&2; exit 1; }
command -v jq >/dev/null || die 'jq is required'
command -v mktemp >/dev/null || die 'mktemp is required'
[[ -f "$backup_status" ]] || die 'backup status is absent'
[[ -f "$check_status" ]] || die 'integrity check status is absent'
[[ "$(jq -er '.result' "$backup_status" 2>/dev/null || true)" == success ]] || die 'latest backup did not succeed'
[[ "$(jq -er '.result' "$check_status" 2>/dev/null || true)" == success ]] || die 'latest integrity check did not succeed'
jq -e '.full == true and .check_mode == "full-read-data"' "$check_status" >/dev/null 2>&1 || die 'full integrity check required to authorize restore drill'
snapshot="$(jq -er '.last_success_snapshot // empty' "$backup_status" 2>/dev/null || true)"
[[ "$snapshot" =~ ^[[:xdigit:]]{8,64}$ ]] || die 'no explicit successful snapshot ID'
if [[ -n "$repository_id" ]]; then
  [[ "$(jq -er '.backend.repository_id // empty' "$backup_status" 2>/dev/null || true)" == "$repository_id" ]] ||
    die 'backup repository identity mismatch'
  [[ "$(jq -er '.backend.repository_id // empty' "$check_status" 2>/dev/null || true)" == "$repository_id" ]] ||
    die 'check repository identity mismatch'
fi

[[ "$staging_root" == /* ]] || die 'staging root must be absolute'
staging_root_check="$(realpath -sm -- "$staging_root")"
[[ ! -L "$staging_root_check" ]] || die 'staging root must not be symlink'
canonical_root="$(realpath -m -- "$staging_root")"
[[ "$canonical_root" != / && "$canonical_root" != /nix/store && "$canonical_root" != /nix/store/* ]] || die 'unsafe staging root'
mkdir -p -- "$staging_root"
[[ ! -L "$staging_root_check" ]] || die 'staging root must not be symlink'
chmod 0700 -- "$staging_root"
staging_root="$(realpath -e "$staging_root")"
work="$(mktemp -d "$staging_root/drill.XXXXXX")"
chmod 0700 "$work"
cleanup() { rm -rf "$work"; }
trap cleanup EXIT INT TERM

# Snapshot ID comes from verified backup status and is passed explicitly;
# `latest` is never used. data.sh creates and verifies a NEW staging directory.
INSTA_NIX_RESTORE_DRILL_STATUS="${INSTA_NIX_RESTORE_DRILL_STATUS:-/var/lib/insta-nix/backup/restore-drill-status.json}" \
  "$data" restore-drill "$snapshot" "$work/staged" --json
