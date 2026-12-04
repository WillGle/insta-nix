#!/usr/bin/env bash
# Use a Restic repository outside the laptop. Restore is always staged.
set -euo pipefail

die() {
  local message="$*"
  if [[ "$mode" == "backup" ]] && declare -F write_status >/dev/null 2>&1; then
    write_status failure 1 "" "$message" || true
  elif [[ "$mode" == "check" ]] && declare -F write_check_status >/dev/null 2>&1; then
    write_check_status failure 1 "$message" || true
  fi
  printf 'error: %s\n' "$message" >&2
  exit 1
}

usage() {
  printf '%s\n' \
    'usage: data.sh backup [--exclude PATTERN] [--tag TAG] [--status PATH] [--json]' \
    '                          [--optional-source PATH]... ABSOLUTE_PATH...' \
    '       data.sh check [--status PATH] [--json] [--read-data-subset N|N%]' \
    '       data.sh retention-plan [--json]' \
    '       data.sh prune --approve-prune [--json]' \
    '       data.sh restore-drill SNAPSHOT_ID NEW_STAGING_DIRECTORY [--status PATH] [--json]' \
    '       data.sh restore SNAPSHOT_ID NEW_STAGING_DIRECTORY' >&2
}

mode="${1:-}"
case "$mode" in
  backup | check | restore | retention-plan | prune | restore-drill) shift ;;
  *)
    usage
    exit 1
    ;;
esac

plan_only=0
if [[ ( "$mode" == backup || "$mode" == restore ) && "${1:-}" == --plan ]]; then
  plan_only=1
  shift
fi

status_path="${INSTA_NIX_BACKUP_STATUS:-}"
structured="${INSTA_NIX_BACKUP_JSON:-0}"
[[ "$structured" == "1" ]] || structured=0

excludes=()
tags=()
required_sources=()
optional_sources=()
snapshot=""
restore_target=""
check_status_path="${INSTA_NIX_BACKUP_CHECK_STATUS:-}"
check_subset=""
check_full=1
check_mode="full-read-data"
restore_drill_status_path="${INSTA_NIX_RESTORE_DRILL_STATUS:-}"
prune_approved=0
keep_daily="${INSTA_NIX_BACKUP_KEEP_DAILY:-7}"
keep_weekly="${INSTA_NIX_BACKUP_KEEP_WEEKLY:-4}"
keep_monthly="${INSTA_NIX_BACKUP_KEEP_MONTHLY:-1}"

case "$mode" in
  backup)
    while (( $# > 0 )); do
      case "$1" in
        --exclude)
          (( $# >= 2 )) || die '--exclude requires a pattern'
          excludes+=("$2")
          shift 2
          ;;
        --tag)
          (( $# >= 2 )) || die '--tag requires a name'
          tags+=("$2")
          shift 2
          ;;
        --status)
          (( $# >= 2 )) || die '--status requires a path'
          status_path="$2"
          shift 2
          ;;
        --json)
          structured=1
          shift
          ;;
        --optional-source)
          (( $# >= 2 )) || die '--optional-source requires a path'
          optional_sources+=("$2")
          shift 2
          ;;
        --)
          shift
          while (( $# > 0 )); do
            required_sources+=("$1")
            shift
          done
          ;;
        -*)
          die 'unknown backup option'
          ;;
        *)
          required_sources+=("$1")
          shift
          ;;
      esac
    done
    (( ${#required_sources[@]} + ${#optional_sources[@]} > 0 )) ||
      die 'supply the source paths explicitly'
    ;;
  check)
    while (( $# > 0 )); do
      case "$1" in
        --status)
          (( $# >= 2 )) || die '--status requires a path'
          check_status_path="$2"
          shift 2
          ;;
        --json)
          structured=1
          shift
          ;;
        --read-data-subset)
          (( $# >= 2 )) || die '--read-data-subset requires n, n/t, or percent'
          check_subset="$2"
          check_full=0
          check_mode="sampled-read-data"
          shift 2
          ;;
        *) die 'usage: data.sh check [--status PATH] [--json] [--read-data-subset N|N%]' ;;
      esac
    done
    ;;
  restore)
    (( $# == 2 )) || die 'usage: data.sh restore SNAPSHOT_ID NEW_STAGING_DIRECTORY'
    snapshot="$1"
    restore_target="$2"
    [[ "$snapshot" =~ ^[[:xdigit:]]{8,64}$ ]] || die 'supply an explicit snapshot ID'
    ;;
  retention-plan)
    (( $# <= 1 )) || die 'usage: data.sh retention-plan [--json]'
    if (( $# == 1 )); then
      [[ "$1" == "--json" ]] || die 'usage: data.sh retention-plan [--json]'
      structured=1
    fi
    ;;
  prune)
    while (( $# > 0 )); do
      case "$1" in
        --approve-prune) prune_approved=1; shift ;;
        --json) structured=1; shift ;;
        *) die 'usage: data.sh prune --approve-prune [--json]' ;;
      esac
    done
    ;;
  restore-drill)
    # Strip optional --status/--json before checking two positional args.
    restore_drill_position=()
    while (( $# > 0 )); do
      case "$1" in
        --status)
          (( $# >= 2 )) || die '--status requires a path'
          restore_drill_status_path="$2"
          shift 2
          ;;
        --json) structured=1; shift ;;
        *) restore_drill_position+=("$1"); shift ;;
      esac
    done
    (( ${#restore_drill_position[@]} == 2 )) ||
      die 'usage: data.sh restore-drill SNAPSHOT_ID NEW_STAGING_DIRECTORY [--status PATH] [--json]'
    snapshot="${restore_drill_position[0]}"
    restore_target="${restore_drill_position[1]}"
    [[ "$snapshot" =~ ^[[:xdigit:]]{8,64}$ ]] || die 'supply an explicit snapshot ID'
    ;;
esac

if (( plan_only )); then
  printf 'Plan: %s using the existing data interface; no data changed.\n' "$mode"
  exit 0
fi

if [[ -n "$status_path" ]]; then
  command -v jq >/dev/null || die 'jq is required for status recording'
fi

started_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
previous_status=""
if [[ -n "$status_path" && -f "$status_path" ]]; then
  previous_status="$(cat -- "$status_path" 2>/dev/null || true)"
fi
previous_last_success="$(jq -r '.last_success // empty' <<<"$previous_status" 2>/dev/null || true)"
previous_last_snapshot="$(jq -r '.last_success_snapshot // empty' <<<"$previous_status" 2>/dev/null || true)"

previous_check_status=""
if [[ -n "$check_status_path" && -f "$check_status_path" ]]; then
  previous_check_status="$(cat -- "$check_status_path" 2>/dev/null || true)"
fi
previous_check_success="$(jq -r '.last_success // empty' <<<"$previous_check_status" 2>/dev/null || true)"
check_attempts=0

backend_kind="unknown"
backend_identity=""
verified_repository_id=""
canonical_sources=()
skipped_optional=()
attempts_made=0

json_array() {
  if (( $# == 0 )); then
    printf '[]'
  else
    # Keep arbitrary path/tag strings intact without treating newlines as
    # additional array elements.
    jq -n '$ARGS.positional' --args "$@"
  fi
}

write_check_status() {
  local result="$1"
  local exit_code="$2"
  local error="${3:-}"
  local finished_at last_success status_dir status_tmp

  [[ -n "$check_status_path" ]] || return 0
  finished_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  if [[ "$result" == "success" ]]; then
    last_success="$finished_at"
  else
    last_success="$previous_check_success"
  fi
  status_dir="$(dirname -- "$check_status_path")"
  mkdir -p -- "$status_dir" || return 1
  status_tmp="$(mktemp "${check_status_path}.tmp.XXXXXX")" || return 1
  if ! jq -n     --argjson schema 1     --arg result "$result"     --argjson exitCode "$exit_code"     --arg checkedAt "$finished_at"     --arg lastAttempt "$finished_at"     --arg lastSuccess "$last_success"     --arg error "$error"     --arg repositoryId "$verified_repository_id"     --arg backendKind "$backend_kind"     --arg backendIdentity "$backend_identity"     --argjson attempts "$check_attempts"     --argjson full "$check_full"     --arg checkMode "$check_mode"     --arg readDataSubset "$check_subset"     '{
      schema:$schema,result:$result,exit_code:$exitCode,
      checked_at:$checkedAt,last_attempt:$lastAttempt,
      last_success:(if $lastSuccess=="" then null else $lastSuccess end),
      check_mode:$checkMode,read_data_subset:(if $readDataSubset=="" then null else $readDataSubset end),full:($full==1),error:(if $error=="" then null else $error end),
      backend:{kind:$backendKind,identity:(if $backendIdentity=="" then null else $backendIdentity end),repository_id:(if $repositoryId=="" then null else $repositoryId end)},
      attempts:$attempts
    }' >"$status_tmp"; then
    rm -f -- "$status_tmp"
    return 1
  fi
  if ! chmod 0644 "$status_tmp"; then
    rm -f "$status_tmp"
    return 1
  fi
  if ! mv -f "$status_tmp" "$check_status_path"; then
    rm -f "$status_tmp"
    return 1
  fi
}

write_status() {
  local result="$1"
  local exit_code="$2"
  local snapshot_id="${3:-}"
  local error="${4:-}"
  local finished_at last_success last_snapshot status_dir status_tmp

  [[ -n "$status_path" ]] || return 0

  finished_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  if [[ "$result" == "success" ]]; then
    last_success="$finished_at"
    last_snapshot="$snapshot_id"
  else
    last_success="$previous_last_success"
    last_snapshot="$previous_last_snapshot"
  fi

  status_dir="$(dirname -- "$status_path")"
  mkdir -p -- "$status_dir" || return 1
  status_tmp="$(mktemp "${status_path}.tmp.XXXXXX")" || return 1

  if ! jq -n \
    --argjson schema 1 \
    --arg result "$result" \
    --argjson exitCode "$exit_code" \
    --arg startedAt "$started_at" \
    --arg lastAttempt "$finished_at" \
    --arg lastSuccess "$last_success" \
    --arg lastSuccessSnapshot "$last_snapshot" \
    --arg snapshotId "$snapshot_id" \
    --arg error "$error" \
    --arg backendKind "$backend_kind" \
    --arg backendIdentity "$backend_identity" \
    --arg repositoryId "$verified_repository_id" \
    --argjson sources "$(json_array "${canonical_sources[@]}")" \
    --argjson skippedOptional "$(json_array "${skipped_optional[@]}")" \
    --argjson tags "$(json_array "${tags[@]}")" \
    --argjson attempts "$attempts_made" \
    '{
      schema: $schema,
      result: $result,
      exit_code: $exitCode,
      started_at: $startedAt,
      last_attempt: $lastAttempt,
      last_success: (if $lastSuccess == "" then null else $lastSuccess end),
      last_success_snapshot: (if $lastSuccessSnapshot == "" then null else $lastSuccessSnapshot end),
      snapshot_id: (if $snapshotId == "" then null else $snapshotId end),
      error: (if $error == "" then null else $error end),
      backend: {
        kind: $backendKind,
        identity: (if $backendIdentity == "" then null else $backendIdentity end),
        repository_id: (if $repositoryId == "" then null else $repositoryId end)
      },
      sources: $sources,
      skipped_optional: $skippedOptional,
      tags: $tags,
      attempts: $attempts
    }' >"$status_tmp"; then
    rm -f -- "$status_tmp"
    return 1
  fi

  chmod 0644 -- "$status_tmp" || {
    rm -f -- "$status_tmp"
    return 1
  }
  mv -f -- "$status_tmp" "$status_path" || {
    rm -f -- "$status_tmp"
    return 1
  }
}

command -v restic >/dev/null || die 'restic is required'
[[ -n "${RESTIC_REPOSITORY:-}" ]] || die 'set RESTIC_REPOSITORY'
[[ -n "${RESTIC_PASSWORD_FILE:-}" ]] || die 'set RESTIC_PASSWORD_FILE'
[[ -f "$RESTIC_PASSWORD_FILE" && -s "$RESTIC_PASSWORD_FILE" ]] ||
  die 'RESTIC_PASSWORD_FILE must be a non-empty regular file'
# Credentials come from a file, never argv or an interactive prompt.
unset RESTIC_PASSWORD RESTIC_PASSWORD_COMMAND

repository="${RESTIC_REPOSITORY}"
# A repository URL must not smuggle an embedded username/password pair into
# process state or logs. Backend-specific credentials belong in protected
# runtime files/services owned by Restic, never in the repository string.
if [[ "$repository" =~ ://[^/@:]+:[^/@]*@ ]]; then
  die 'embedded repository credentials are not allowed; use a credential file'
fi

vault_mount="${INSTA_NIX_VAULT_MOUNT:-/mnt/vault}"
if canonical_vault_mount="$(realpath -e -- "$vault_mount" 2>/dev/null)"; then
  vault_mount="$canonical_vault_mount"
else
  # Keep the safe default for diagnostics when Vault is not mounted. A source
  # under Vault still requires a mounted, identity-checked Vault at runtime.
  vault_mount="$(realpath -m -- "$vault_mount")"
fi

case "$repository" in
  /* | local:/*)
    backend_kind="local"
    local_repository="${repository#local:}"
    repository="$(realpath -e -- "$local_repository")" ||
      die 'local repository does not exist; explicit enrollment/init is required'
    [[ "$repository" != "$vault_mount" && "$repository" != "$vault_mount"/* ]] ||
      die 'keep backup storage separate from Vault'
    root_device="$(stat -c %d /)" || die 'cannot determine the root filesystem'
    repository_device="$(stat -c %d -- "$repository")" ||
      die 'cannot determine the repository filesystem'
    [[ "$root_device" != "$repository_device" ]] ||
      die 'keep backup storage off the system filesystem'
    if mountpoint -q "$vault_mount"; then
      vault_device="$(stat -c %d -- "$vault_mount")" ||
        die 'cannot determine the Vault filesystem'
      [[ "$vault_device" != "$repository_device" ]] ||
        die 'keep backup storage off the Vault filesystem'
    fi
    repository_fstype="$(findmnt -nro FSTYPE --target "$repository" 2>/dev/null || true)"
    [[ -n "$repository_fstype" ]] || die 'cannot determine the repository filesystem type'
    case "$repository_fstype" in
      tmpfs | ramfs | devtmpfs)
        [[ "${INSTA_NIX_BACKUP_TEST_FIXTURE:-0}" == "1" ]] ||
          die 'refuse a memory-backed backup destination'
        ;;
    esac
    if [[ -n "${INSTA_NIX_BACKUP_EXPECTED_MOUNT:-}" ]]; then
      expected_mount="$(realpath -e -- "$INSTA_NIX_BACKUP_EXPECTED_MOUNT")" ||
        die 'expected backup mount is absent'
      mountpoint -q "$expected_mount" || die 'expected backup mount is not mounted'
      case "$repository" in
        "$expected_mount" | "$expected_mount"/*) ;;
        *) die 'repository is outside the expected backup mount' ;;
      esac
      expected_mount_id="$(findmnt -nro MAJ:MIN --mountpoint "$expected_mount" 2>/dev/null || true)"
      repository_mount_id="$(findmnt -nro MAJ:MIN --target "$repository" 2>/dev/null || true)"
      [[ "$expected_mount_id" == "$repository_mount_id" ]] ||
        die 'repository is not on the expected backup mount identity'
    fi
    if [[ -n "${INSTA_NIX_BACKUP_EXPECTED_DEVICE:-}" ]]; then
      expected_device_id="$(lsblk -dnro MAJ:MIN -- "$INSTA_NIX_BACKUP_EXPECTED_DEVICE" 2>/dev/null || true)"
      [[ -n "$expected_device_id" ]] || die 'expected backup device is unavailable'
      repository_mount_id="$(findmnt -nro MAJ:MIN --target "$repository" 2>/dev/null || true)"
      [[ "$expected_device_id" == "$repository_mount_id" ]] ||
        die 'repository filesystem does not match the expected device'
    fi
    if [[ -n "${INSTA_NIX_BACKUP_EXPECTED_FSTYPE:-}" ]]; then
      [[ "$repository_fstype" == "$INSTA_NIX_BACKUP_EXPECTED_FSTYPE" ]] ||
        die 'repository filesystem type does not match the expected type'
    fi
    backend_identity="sha256:$(printf '%s' "$repository" | sha256sum | cut -d' ' -f1)"
    ;;
  sftp:* | rest:* | s3:* | b2:* | azure:* | gs:* | swift:* | rclone:*)
    backend_kind="remote"
    [[ "${INSTA_NIX_BACKUP_REMOTE_APPROVED:-0}" == "1" || "${INSTA_NIX_BACKUP_REMOTE_APPROVED:-0}" == "true" ]] ||
      die 'remote repository requires explicit owner approval'
    [[ -n "${INSTA_NIX_BACKUP_REPOSITORY_ID:-}" ]] ||
      die 'remote repository requires a pinned repository ID'
    backend_identity="sha256:$(printf '%s' "$repository" | sha256sum | cut -d' ' -f1)"
    ;;
  *)
    die "use an absolute backup path or a supported remote repository"
    ;;
esac

if [[ -n "${INSTA_NIX_BACKUP_REPOSITORY_ID:-}" ]]; then
  verified_repository_id="$(
    restic --password-file "$RESTIC_PASSWORD_FILE" cat config 2>/dev/null |
      jq -r '.id // empty' 2>/dev/null || true
  )"
  [[ -n "$verified_repository_id" ]] ||
    die 'cannot verify repository identity; explicit enrollment is required'
  [[ "$verified_repository_id" == "$INSTA_NIX_BACKUP_REPOSITORY_ID" ]] ||
    die 'repository identity does not match the approved repository'
fi

if [[ "$mode" == "backup" || "$mode" == "check" || "$mode" == "prune" || "$mode" == "retention-plan" ]]; then
  if [[ -n "${INSTA_NIX_BACKUP_LOCK:-}" ]]; then
    command -v flock >/dev/null || die 'flock is required for the backup lock'
    mkdir -p -- "$(dirname -- "$INSTA_NIX_BACKUP_LOCK")" ||
      die 'cannot create the backup lock directory'
    exec 9>"$INSTA_NIX_BACKUP_LOCK" || die 'cannot open the backup lock'
    flock -n 9 || die 'another backup, check, retention, or prune operation is already running'
  fi
fi

validate_source() {
  local input="$1"
  local required="$2"
  local canonical source_mount_id vault_mount_id actual_vault_id expected_vault_id
  local on_vault=0

  [[ "$input" == /* ]] || die "source is not absolute: $input"
  # realpath -m canonicalizes an existing parent and resolves .. without
  # requiring an optional source to exist yet.
  canonical="$(realpath -m -- "$input")" || die "cannot canonicalize source: $input"
  case "$canonical" in
    / | /nix | /nix/*) die "refuse to back up root or Nix paths: $canonical" ;;
  esac

  if [[ ! -e "$canonical" ]]; then
    if [[ "$required" == "1" ]]; then
      missing_required+=("$canonical")
    else
      skipped_optional+=("$canonical")
    fi
    return 0
  fi
  canonical="$(realpath -e -- "$canonical")" || die "cannot canonicalize source: $input"

  case "$canonical" in
    "$vault_mount" | "$vault_mount"/*) on_vault=1 ;;
  esac
  source_mount_id="$(findmnt -nro MAJ:MIN --target "$canonical" 2>/dev/null || true)"
  if mountpoint -q "$vault_mount"; then
    vault_mount_id="$(findmnt -nro MAJ:MIN --mountpoint "$vault_mount" 2>/dev/null || true)"
    if [[ -n "$source_mount_id" && -n "$vault_mount_id" && "$source_mount_id" == "$vault_mount_id" ]]; then
      on_vault=1
    fi
  fi

  if (( on_vault )); then
    mountpoint -q "$vault_mount" || die 'Vault is not mounted'
    if [[ -n "${INSTA_NIX_VAULT_DEVICE:-}" ]]; then
      actual_vault_id="$(findmnt -nro MAJ:MIN --mountpoint "$vault_mount" 2>/dev/null || true)"
      expected_vault_id="$(lsblk -dnro MAJ:MIN -- "$INSTA_NIX_VAULT_DEVICE" 2>/dev/null || true)"
      [[ -n "$actual_vault_id" && -n "$expected_vault_id" ]] ||
        die 'cannot verify the Vault mount identity'
      [[ "$actual_vault_id" == "$expected_vault_id" ]] ||
        die 'Vault mount identity does not match the configured device'
    fi
  fi

  if [[ "$backend_kind" == "local" ]]; then
    case "$canonical" in
      "$repository" | "$repository"/*) die "source is inside the backup destination: $canonical" ;;
    esac
    case "$repository" in
      "$canonical" | "$canonical"/*) die "backup destination is inside source: $canonical" ;;
    esac
  fi

  canonical_sources+=("$canonical")
}

if [[ "$mode" == "backup" ]]; then
  missing_required=()
  for source in "${required_sources[@]}"; do
    validate_source "$source" 1
  done
  for source in "${optional_sources[@]}"; do
    validate_source "$source" 0
  done
  if (( ${#missing_required[@]} > 0 )); then
    die "required source is missing: ${missing_required[*]}"
  fi
  (( ${#canonical_sources[@]} > 0 )) || die 'no usable source paths remain'
fi

# ------------------------------------------------------- C04 check/retention
# shellcheck disable=SC2054
retention_policy_args=(
  --keep-last 1
  --keep-daily "$keep_daily"
  --keep-weekly "$keep_weekly"
  --keep-monthly "$keep_monthly"
  --group-by=host,paths
)

validate_retention_policy() {
  local value
  for value in "$keep_daily" "$keep_weekly" "$keep_monthly"; do
    [[ "$value" =~ ^[0-9]+$ ]] || die 'retention values must be non-negative integers'
  done
  # `keep-last 1` is always explicit; zero daily/weekly/monthly is still safe.
}

write_restore_drill_status() {
  local result="$1"
  local exit_code="$2"
  local error="${3:-}"
  local finished_at status_dir status_tmp previous_success
  [[ -n "$restore_drill_status_path" ]] || return 0
  finished_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  previous_success=""
  if [[ -f "$restore_drill_status_path" ]]; then
    previous_success="$(jq -r '.last_success // empty' "$restore_drill_status_path" 2>/dev/null || true)"
  fi
  if [[ "$result" == "success" ]]; then
    previous_success="$finished_at"
  fi
  status_dir="$(dirname -- "$restore_drill_status_path")"
  mkdir -p "$status_dir" || return 1
  status_tmp="$(mktemp "${restore_drill_status_path}.tmp.XXXXXX")" || return 1
  if ! jq -n --argjson schema 1 --arg result "$result" --argjson exitCode "$exit_code"     --arg lastAttempt "$finished_at" --arg lastSuccess "$previous_success"     --arg snapshotId "$snapshot" --arg repositoryId "$verified_repository_id"     --arg backendKind "$backend_kind" --arg backendIdentity "$backend_identity"     --arg error "$error"     '{schema:$schema,result:$result,exit_code:$exitCode,last_attempt:$lastAttempt,
      last_success:(if $lastSuccess=="" then null else $lastSuccess end),
      last_success_snapshot:(if $snapshotId=="" then null else $snapshotId end),
      snapshot_id:(if $snapshotId=="" then null else $snapshotId end),
      restore_drill:"staged-restore-verify+content-verification",
      verification:"restic restore --verify",full_restore:true,
      backend:{kind:$backendKind,identity:(if $backendIdentity=="" then null else $backendIdentity end),repository_id:(if $repositoryId=="" then null else $repositoryId end)},
      error:(if $error=="" then null else $error end)}' >"$status_tmp"; then
    rm -f "$status_tmp"
    return 1
  fi
  if ! chmod 0644 "$status_tmp"; then
    rm -f "$status_tmp"
    return 1
  fi
  if ! mv -f "$status_tmp" "$restore_drill_status_path"; then
    rm -f "$status_tmp"
    return 1
  fi
}

if [[ "$mode" == "check" ]]; then
  check_attempts=1
  check_args=(--password-file "$RESTIC_PASSWORD_FILE" check)
  if [[ "$check_full" == 1 ]]; then
    check_args+=(--read-data)
  else
    check_args+=(--read-data-subset "$check_subset")
  fi
  check_stdout="$(mktemp "${TMPDIR:-/tmp}/insta-nix-check.XXXXXX")"
  check_stderr="$(mktemp "${TMPDIR:-/tmp}/insta-nix-check.XXXXXX")"
  if restic "${check_args[@]}" >"$check_stdout" 2>"$check_stderr"; then
    check_rc=0
  else
    check_rc=$?
  fi
  rm -f "$check_stdout" "$check_stderr"
  if (( check_rc != 0 )); then
    if ! write_check_status failure "$check_rc" 'restic check failed'; then
      printf 'error: integrity check failed and status could not be written\n' >&2
      exit 1
    fi
    if [[ "$structured" == 1 ]]; then
      jq -n --argjson schema 1 --arg result failed --argjson exitCode "$check_rc" \
        --arg checkMode "$check_mode" --argjson full "$check_full" \
        '{schema:$schema,result:$result,exit_code:$exitCode,check_mode:$checkMode,full:($full==1)}' >&2
    fi
    die 'restic integrity check failed'
  fi
  if ! write_check_status success 0 ""; then
    printf 'error: integrity check succeeded but status could not be written\n' >&2
    exit 1
  fi
  if [[ "$structured" == 1 ]]; then
    jq -n --argjson schema 1 --arg result success --arg checkMode "$check_mode" \
      --argjson full "$check_full" --arg repositoryId "$verified_repository_id" \
      '{schema:$schema,result:$result,check_mode:$checkMode,full:($full==1),repository_id:(if $repositoryId=="" then null else $repositoryId end)}'
  fi
  exit 0
fi

if [[ "$mode" == "retention-plan" || "$mode" == "prune" ]]; then
  validate_retention_policy
  retention_tmp="$(mktemp -d "${TMPDIR:-/tmp}/insta-nix-retention.XXXXXX")"
  trap 'rm -rf "$retention_tmp"' EXIT

  if [[ "$mode" == "retention-plan" ]]; then
    if ! restic --password-file "$RESTIC_PASSWORD_FILE" forget --dry-run --json \
      "${retention_policy_args[@]}" >"$retention_tmp/plan.json" 2>"$retention_tmp/error"; then
      die 'retention dry-run failed; no snapshots were removed'
    fi
    jq -e 'type == "array"' "$retention_tmp/plan.json" >/dev/null ||
      die 'cannot parse retention dry-run; no snapshots were removed'
    jq -n --argjson schema 1 --arg result dry-run \
      --arg repositoryId "$verified_repository_id" \
      --argjson keepDaily "$keep_daily" --argjson keepWeekly "$keep_weekly" \
      --argjson keepMonthly "$keep_monthly" --argjson plan "$(cat "$retention_tmp/plan.json")" \
      '{schema:$schema,result:$result,repository_id:(if $repositoryId=="" then null else $repositoryId end),
        retention:{keep_last:1,keep_daily:$keepDaily,keep_weekly:$keepWeekly,keep_monthly:$keepMonthly,group_by:"host,paths"},
        dry_run:true,prune:false,plan:$plan}'
    exit 0
  fi

  # C04 production pruning is independently opt-in; never infer from timer.
  [[ "$prune_approved" == 1 && ( "${INSTA_NIX_BACKUP_PRUNE_APPROVED:-0}" == "1" || "${INSTA_NIX_BACKUP_PRUNE_APPROVED:-0}" == "true" ) ]] ||
    die 'pruning requires --approve-prune and INSTA_NIX_BACKUP_PRUNE_APPROVED=1'
  [[ -n "${INSTA_NIX_BACKUP_REPOSITORY_ID:-}" && -n "$verified_repository_id" ]] ||
    die 'pruning requires a verified pinned repository identity'
  [[ "${INSTA_NIX_BACKUP_REPOSITORY_ID}" == "$verified_repository_id" ]] ||
    die 'repository identity is uncertain; refusing pruning'

  backup_status_path="${INSTA_NIX_BACKUP_STATUS:-/var/lib/insta-nix/backup/status.json}"
  check_status_path_for_prune="${INSTA_NIX_BACKUP_CHECK_STATUS:-/var/lib/insta-nix/backup/check-status.json}"
  [[ -f "$backup_status_path" && -f "$check_status_path_for_prune" ]] ||
    die 'pruning requires recorded successful backup and integrity check'
  latest_backup_result="$(jq -er '.result' "$backup_status_path" 2>/dev/null || true)"
  latest_check_result="$(jq -er '.result' "$check_status_path_for_prune" 2>/dev/null || true)"
  [[ "$latest_backup_result" == success && "$latest_check_result" == success ]] ||
    die 'never prune when latest backup or check failed'
  latest_snapshot="$(jq -er '.last_success_snapshot // empty' "$backup_status_path" 2>/dev/null || true)"
  checked_repository="$(jq -er '.backend.repository_id // empty' "$check_status_path_for_prune" 2>/dev/null || true)"
  backup_repository="$(jq -er '.backend.repository_id // empty' "$backup_status_path" 2>/dev/null || true)"
  [[ "$latest_snapshot" =~ ^[[:xdigit:]]{8,64}$ ]] || die 'no verified recovery snapshot recorded'
  [[ "$checked_repository" == "$verified_repository_id" ]] || die 'check repository identity is uncertain'
  [[ "$backup_repository" == "$verified_repository_id" || -z "$backup_repository" ]] ||
    die 'backup repository identity is uncertain'
  [[ "$(jq -er '.check_mode // "full-read-data"' "$check_status_path_for_prune" 2>/dev/null || true)" == full-read-data && \
    "$(jq -er '.full // true' "$check_status_path_for_prune" 2>/dev/null || true)" == true ]] ||
    die 'sampled check cannot authorize pruning; a full check is required'

  # Re-run full integrity immediately before deletion; don't trust old status.
  if ! restic --password-file "$RESTIC_PASSWORD_FILE" check --read-data >/dev/null 2>&1; then
    die 'latest full integrity check failed; no snapshots were removed'
  fi
  restic --password-file "$RESTIC_PASSWORD_FILE" snapshots --json "$latest_snapshot" >"$retention_tmp/snapshots.json" 2>/dev/null ||
    die 'verified recovery snapshot is unavailable; no snapshots were removed'
  jq -e --arg id "$latest_snapshot" 'type=="array" and any(.[]; .id == $id)' \
    "$retention_tmp/snapshots.json" >/dev/null || die 'snapshot ID verification failed'

  # Safe policy dry-run first; inspect it, then apply same args. No --unsafe.
  restic --password-file "$RESTIC_PASSWORD_FILE" forget --dry-run --json \
    "${retention_policy_args[@]}" >"$retention_tmp/plan.json" 2>/dev/null ||
    die 'retention dry-run failed; no snapshots were removed'
  jq -e 'type=="array"' "$retention_tmp/plan.json" >/dev/null || die 'cannot parse retention plan'
  # The dry-run output itself is not used as proof of future repository state;
  # actual forget revalidates under our exclusive app lock and restic lock.
  if ! restic --password-file "$RESTIC_PASSWORD_FILE" forget \
    "${retention_policy_args[@]}" >/dev/null 2>/dev/null; then
    die 'retention forget failed; no prune will be attempted'
  fi
  if ! restic --password-file "$RESTIC_PASSWORD_FILE" prune >/dev/null 2>/dev/null; then
    die 'retention prune failed'
  fi
  # Verify repository and preserved recovery snapshot after deletion.
  restic --password-file "$RESTIC_PASSWORD_FILE" check --read-data >/dev/null 2>&1 ||
    die 'post-prune integrity check failed'
  restic --password-file "$RESTIC_PASSWORD_FILE" snapshots --json "$latest_snapshot" >"$retention_tmp/after.json" 2>/dev/null ||
    die 'post-prune recovery snapshot verification failed'
  jq -e --arg id "$latest_snapshot" 'type=="array" and any(.[]; .id==$id)' \
    "$retention_tmp/after.json" >/dev/null || die 'post-prune recovery snapshot missing'
  if [[ "$structured" == 1 ]]; then
    jq -n --argjson schema 1 --arg result success --arg repositoryId "$verified_repository_id" \
      --arg snapshotId "$latest_snapshot" \
      '{schema:$schema,result:$result,operation:"forget+prune",explicit_opt_in:true,dry_run_first:true,repository_id:$repositoryId,preserved_snapshot:$snapshotId,post_prune_check:true}'
  fi
  exit 0
fi

if [[ "$mode" == "restore-drill" ]]; then
  # Never accept `latest`; explicit ID is checked before any restore.
  [[ "$snapshot" != latest ]] || die 'supply an explicit snapshot ID, not latest'
  restore_target="$(realpath -m -- "$restore_target")"
  [[ "$restore_target" != / && "$restore_target" != "$repository" && "$restore_target" != "$repository"/* ]] ||
    die 'wrong restore destination; no live/repository overwrite'
  [[ "$restore_target" != "$vault_mount" && "$restore_target" != "$vault_mount"/* ]] ||
    die 'restore drill cannot write into Vault'
  [[ "$restore_target" != /nix/store && "$restore_target" != /nix/store/* ]] || die 'cannot restore into Nix store'
  [[ ! -e "$restore_target" && ! -L "$restore_target" ]] || die 'restore requires a new staging directory'
  restic --password-file "$RESTIC_PASSWORD_FILE" snapshots --json "$snapshot" >"${TMPDIR:-/tmp}/insta-nix-snapshot.$$.json" 2>/dev/null ||
    die 'snapshot ID is unavailable'
  if ! jq -e --arg id "$snapshot" 'type=="array" and any(.[]; .id==$id)' \
    "${TMPDIR:-/tmp}/insta-nix-snapshot.$$.json" >/dev/null; then
    rm -f "${TMPDIR:-/tmp}/insta-nix-snapshot.$$.json"
    die 'snapshot ID verification failed'
  fi
  rm -f "${TMPDIR:-/tmp}/insta-nix-snapshot.$$.json"
  umask 077
  mkdir "$restore_target" || die 'restore requires a new staging directory'
  restore_target="$(realpath -e -- "$restore_target")"
  if ! restic --password-file "$RESTIC_PASSWORD_FILE" restore --verify \
    --target "$restore_target" "$snapshot" >/dev/null 2>/dev/null; then
    if ! write_restore_drill_status failure 1 'restic restore --verify failed'; then
      printf 'error: restore drill failed and status could not be written\n' >&2
      exit 1
    fi
    die 'restic restore --verify failed'
  fi
  # `restic restore --verify` compares restored content with snapshot content.
  # Require staged output, never a live target, and never silently pass empty.
  [[ -e "$restore_target" ]] || die 'restore produced no staging output'
  if ! write_restore_drill_status success 0 ""; then
    printf 'error: restore drill succeeded but status could not be written\n' >&2
    exit 1
  fi
  if [[ "$structured" == 1 ]]; then
    jq -n --argjson schema 1 --arg result success --arg snapshotId "$snapshot" \
      '{schema:$schema,result:$result,snapshot_id:$snapshotId,restore_drill:"staged-restore-verify+content-verification",full_restore:true}'
  fi
  exit 0
fi

if [[ "$mode" == "restore" ]]; then
  umask 077
  mkdir -- "$restore_target" || die 'restore requires a new staging directory'
  exec restic --password-file "$RESTIC_PASSWORD_FILE" \
    restore --verify --target "$restore_target" "$snapshot"
fi

tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/insta-nix-backup.XXXXXX")" ||
  die 'cannot create a temporary directory'
cleanup() {
  rm -rf -- "$tmpdir"
}
trap cleanup EXIT

restic_args=(backup --password-file "$RESTIC_PASSWORD_FILE")
if [[ "$structured" == "1" || -n "$status_path" ]]; then
  restic_args+=(--json)
fi
for tag in "${tags[@]}"; do
  restic_args+=(--tag "$tag")
done
for pattern in "${excludes[@]}"; do
  restic_args+=(--exclude "$pattern")
done
restic_args+=(--)
restic_args+=("${canonical_sources[@]}")

retries="${INSTA_NIX_BACKUP_RETRIES:-}"
if [[ "$backend_kind" == "remote" ]]; then
  retries="${retries:-3}"
else
  retries=1
fi
[[ "$retries" =~ ^[1-9]$|^10$ ]] || die 'backup retry count must be between 1 and 10'
retry_delay="${INSTA_NIX_BACKUP_RETRY_DELAY:-30}"
if [[ ! "$retry_delay" =~ ^[0-9]+$ ]] || (( retry_delay > 3600 )); then
  die 'backup retry delay must be between 0 and 3600 seconds'
fi

stdout_file="$tmpdir/stdout"
stderr_file="$tmpdir/stderr"
backup_rc=1
while :; do
  attempts_made=$((attempts_made + 1))
  set +e
  restic "${restic_args[@]}" >"$stdout_file" 2>"$stderr_file"
  backup_rc=$?
  set -e
  (( backup_rc == 0 )) && break
  (( attempts_made >= retries )) && break
  sleep "$retry_delay"
done

if (( backup_rc != 0 )); then
  if [[ "$structured" == "1" ]]; then
    jq -n \
      --argjson schema 1 \
      --arg result failed \
      --argjson exitCode "$backup_rc" \
      --argjson attempts "$attempts_made" \
      --arg backend "$backend_identity" \
      '{schema: $schema, result: $result, exit_code: $exitCode, attempts: $attempts, backend: $backend}' >&2
  else
    cat -- "$stderr_file" >&2 || true
  fi
  die "restic backup failed with exit code $backup_rc after $attempts_made attempt(s)"
fi

snapshot_id=""
if [[ "$structured" == "1" || -n "$status_path" ]]; then
  snapshot_id="$(
    jq -r 'select(.message_type == "summary") | .snapshot_id // empty' "$stdout_file" 2>/dev/null |
      tail -n 1 || true
  )"
  [[ -n "$snapshot_id" ]] ||
    die 'backup finished without a usable snapshot ID'
fi

if ! write_status success 0 "$snapshot_id" ""; then
  printf 'error: backup succeeded but status could not be written\n' >&2
  exit 1
fi

if [[ "$structured" == "1" ]]; then
  jq -n \
    --argjson schema 1 \
    --arg result success \
    --arg snapshotId "$snapshot_id" \
    --arg backend "$backend_identity" \
    --argjson attempts "$attempts_made" \
    '{schema: $schema, result: $result, snapshot_id: $snapshotId, backend: $backend, attempts: $attempts}'
elif [[ -n "$status_path" ]]; then
  printf 'backup complete: snapshot %s\n' "$snapshot_id"
else
  cat -- "$stdout_file"
  cat -- "$stderr_file" >&2
fi
