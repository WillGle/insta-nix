#!/usr/bin/env bash
# C03 application-consistent, staged exports. Never modifies application data.
set -euo pipefail
umask 077

die() {
  printf 'app-snapshot: %s\n' "$*" >&2
  exit 1
}

usage() {
  printf '%s\n' \
    'usage: app-snapshot prepare --applications FILE --staging-root DIR' \
    '       app-snapshot backup --applications FILE --staging-root DIR' \
    '                          --data INSTA_NIX_DATA [--] DATA_ARGS...' \
    '       app-snapshot cleanup STAGING_ROOT STAGE' >&2
}

mode="${1:-}"
case "$mode" in
  prepare | backup | cleanup) shift ;;
  *)
    usage
    exit 1
    ;;
esac

applications_file=""
staging_root=""
data=""
stage=""
original_args=()

if [[ "$mode" == "cleanup" ]]; then
  (( $# == 2 )) || die 'cleanup requires staging root and stage'
  root_check="$(realpath -sm -- "$1")"
  stage_check="$(realpath -sm -- "$2")"
  [[ ! -L "$root_check" && ! -L "$stage_check" ]] || die 'refuse symlink staging cleanup'
  staging_root="$(realpath -m -- "$1")"
  stage="$(realpath -m -- "$2")"
  [[ "$stage" == "$staging_root"/run.* && "$stage" != "$staging_root" ]] ||
    die 'refuse cleanup outside an owned staging directory'
  rm -rf -- "$stage"
  exit 0
fi

while (( $# > 0 )); do
  case "$1" in
    --applications)
      (( $# >= 2 )) || die '--applications requires a file'
      applications_file="$2"
      shift 2
      ;;
    --staging-root)
      (( $# >= 2 )) || die '--staging-root requires an absolute directory'
      staging_root="$2"
      shift 2
      ;;
    --data)
      (( $# >= 2 )) || die '--data requires an executable'
      data="$2"
      shift 2
      ;;
    --)
      shift
      original_args=("$@")
      break
      ;;
    *)
      if [[ "$mode" == "backup" ]]; then
        original_args+=("$1")
        shift
      else
        die 'unknown argument'
      fi
      ;;
  esac
done

[[ -n "$applications_file" && -f "$applications_file" ]] || die 'applications manifest is required'
[[ -n "$staging_root" && "$staging_root" == /* ]] || die 'staging root must be absolute'
command -v jq >/dev/null || die 'jq is required'
command -v sqlite3 >/dev/null || die 'sqlite3 is required'
command -v realpath >/dev/null || die 'realpath is required'

applications_file="$(realpath -e -- "$applications_file")"
# Strip trailing slashes without resolving symlinks before checking the root.
staging_root_check="$(realpath -sm -- "$staging_root")"
[[ ! -L "$staging_root_check" ]] || die 'staging root must not be a symlink'
staging_root="$(realpath -m -- "$staging_root")"
[[ "$staging_root" != / && "$staging_root" != /nix/store && "$staging_root" != /nix/store/* ]] ||
  die 'unsafe staging root'
mkdir -p -- "$staging_root"
[[ ! -L "$staging_root" ]] || die 'staging root must not be a symlink'
staging_root="$(realpath -e -- "$staging_root")"
chmod 0700 -- "$staging_root"

# Ensure no source/application directory can be confused with our owned stage.
if jq -e 'type != "object" or ((.schema // 1) != 1)' "$applications_file" >/dev/null 2>&1; then
  die 'invalid applications manifest schema'
fi

canonical_existing() {
  local path="$1"
  [[ "$path" == /* ]] || die 'application paths must be absolute'
  [[ -e "$path" ]] || return 1
  realpath -e -- "$path"
}

sqlite_quote() {
  # Single quotes are the SQLite dot-command string delimiter.
  local value="$1"
  value=${value//\'/\'\'}
  printf '%s' "$value"
}

sqlite_online_backup() {
  local source="$1"
  local destination="$2"
  local canonical_source
  canonical_source="$(canonical_existing "$source")" || die 'SQLite source is unavailable'
  [[ -f "$canonical_source" ]] || die 'SQLite source is not a regular file'
  [[ ! -e "$destination" && ! -L "$destination" ]] || die 'SQLite staging destination already exists'
  # Supported online backup API; never copy only the main DB while WAL is live.
  sqlite3 -readonly -batch -noheader "$canonical_source" \
    ".timeout 5000" ".backup '$(sqlite_quote "$destination")'" >/dev/null 2>/dev/null ||
    die 'SQLite online backup failed'
  [[ -f "$destination" ]] || die 'SQLite backup did not create output'
  local integrity
  integrity="$(sqlite3 -readonly -batch -noheader "$destination" 'PRAGMA integrity_check;' 2>/dev/null)" ||
    die 'SQLite integrity check failed'
  [[ "${integrity,,}" == "ok" ]] || die 'SQLite integrity check failed'
}

app_status_json="[]"
applications_output="[]"
status_dir=""
apps_dir=""

emit_app_status() {
  local name="$1"
  local kind="$2"
  local status="$3"
  local consistency="$4"
  local required="$5"
  local output="$6"
  local record
  record="$(jq -n \
    --arg name "$name" --arg kind "$kind" --arg status "$status" \
    --arg consistency "$consistency" --argjson required "$required" \
    --arg output "$output" \
    '{name:$name,kind:$kind,status:$status,consistency:$consistency,required:$required,output:(if $output=="" then null else $output end)}')"
  app_status_json="$(jq -c --argjson item "$record" '. + [$item]' <<<"$app_status_json")"
  printf '%s\n' "$record" >"$status_dir/$name.json"
  chmod 0600 "$status_dir/$name.json"
}

prepare_applications() {
  local root="$1"
  local count index name kind enabled required source database command output consistency
  status_dir="$root/application-status"
  apps_dir="$root/applications"
  mkdir -p "$status_dir" "$apps_dir"
  chmod 0700 "$status_dir" "$apps_dir"

  count="$(jq -er '.applications | length' "$applications_file")" || die 'invalid applications list'
  for (( index = 0; index < count; index++ )); do
    name="$(jq -er ".applications[$index].name" "$applications_file")" || die 'application name is required'
    [[ "$name" =~ ^[a-zA-Z0-9][a-zA-Z0-9._-]*$ && "$name" != .* && "$name" != *..* ]] ||
      die 'invalid application name'
    kind="$(jq -er ".applications[$index].kind" "$applications_file")" || die 'application kind is required'
    consistency="$(jq -er ".applications[$index].consistency" "$applications_file")" ||
      die 'application consistency is required'
    enabled="$(jq -r ".applications[$index] | if .enabled == null then true else .enabled end" "$applications_file")"
    required="$(jq -r ".applications[$index] | if .required == null then true else .required end" "$applications_file")"
    [[ "$required" == "true" || "$required" == "false" ]] || die 'invalid required flag'
    if [[ "$enabled" != "true" ]]; then
      emit_app_status "$name" "$kind" disabled "$consistency" "$required" ""
      continue
    fi

    source="$(jq -r ".applications[$index].source // empty" "$applications_file")"
    database="$(jq -r ".applications[$index].database // empty" "$applications_file")"
    command="$(jq -r ".applications[$index].command // empty" "$applications_file")"
    output="$(jq -r ".applications[$index].output // empty" "$applications_file")"
    local app_out="$apps_dir/$name"

    # Unsafe/unknown modes never silently fall back to copying a live database.
    case "$consistency" in
      flock | sqlite-native | sqlite-online | app-native | filesystem) ;;
      manual-export)
        if [[ "$(jq -r ".applications[$index] | if .ownerApproved == null then false else .ownerApproved end" "$applications_file")" != "true" ]]; then
          if [[ "$required" == "true" ]]; then
            die "required application needs owner-approved manual export: $name"
          fi
          emit_app_status "$name" "$kind" omitted-unapproved-manual-export "$consistency" "$required" ""
          continue
        fi
        ;;
      quiesced)
        if [[ "$required" == "true" ]]; then
          die "application requires owner-approved quiesce/manual export; no safe automatic hook: $name"
        fi
        emit_app_status "$name" "$kind" omitted-requires-quiesce "$consistency" "$required" ""
        continue
        ;;
      *)
        if [[ "$required" == "true" ]]; then
          die "application has no safe export mode: $name"
        fi
        emit_app_status "$name" "$kind" omitted-unsafe-consistency "$consistency" "$required" ""
        continue
        ;;
    esac

    case "$kind" in
      atomic-note)
        local task_file lock_file
        task_file="$(canonical_existing "$source")" || {
          if [[ "$required" == "true" ]]; then die "Atomic Note source is unavailable: $name"; fi
          emit_app_status "$name" "$kind" omitted-unavailable "$consistency" "$required" ""
          continue
        }
        [[ -f "$task_file" ]] || die 'Atomic Note source is not a regular file'
        lock_file="$task_file.lock"
        local lock_fd=""
        if [[ -e "$lock_file" ]]; then
          [[ ! -L "$lock_file" ]] || die 'Atomic Note lock must not be a symlink'
          exec 8<"$lock_file" || die 'cannot open Atomic Note lock'
          flock -n -s 8 || die 'Atomic Note is being modified'
          lock_fd=8
        fi
        mkdir "$app_out"
        cp -- "$task_file" "$app_out/atomic_tasks"
        if [[ -e "$task_file.done" ]]; then
          [[ -f "$task_file.done" && ! -L "$task_file.done" ]] || die 'Atomic Note done file is unsafe'
          cp -- "$task_file.done" "$app_out/atomic_tasks.done"
        fi
        # Re-check the source after copying while holding the app's shared lock.
        cmp -s -- "$task_file" "$app_out/atomic_tasks" || die 'Atomic Note changed during export'
        if [[ "$lock_fd" == 8 ]]; then
          flock -u 8 || true
          exec 8<&- || true
        fi
        ;;
      screen-time)
        local screen_time_command home state_dir
        screen_time_command="${command:-screen-time}"
        if [[ "$screen_time_command" == */* ]]; then
          [[ "$screen_time_command" == /* && -x "$screen_time_command" ]] ||
            die 'Screen Time command must be an absolute executable'
        else
          command -v "$screen_time_command" >/dev/null || {
            if [[ "$required" == "true" ]]; then die "Screen Time is unavailable: $name"; fi
            emit_app_status "$name" "$kind" omitted-unavailable "$consistency" "$required" ""
            continue
          }
        fi
        database="$(canonical_existing "$database")" || {
          if [[ "$required" == "true" ]]; then die "Screen Time DB is unavailable: $name"; fi
          emit_app_status "$name" "$kind" omitted-unavailable "$consistency" "$required" ""
          continue
        }
        [[ -f "$database" ]] || die 'Screen Time DB is not a regular file'
        home="$(jq -r ".applications[$index].home // empty" "$applications_file")"
        state_dir="$(jq -r ".applications[$index].stateDirectory // empty" "$applications_file")"
        [[ "$home" == /* && "$state_dir" == /* ]] || die 'Screen Time home/stateDirectory must be explicit absolute paths'
        # No quiesce and no app restart. Native snapshot uses supported
        # SQLite VACUUM INTO internally and does not mutate application state.
        if ! env HOME="$home" SCREEN_TIME_DB="$database" SCREEN_TIME_STATE_DIR="$state_dir" \
          "$screen_time_command" snapshot --to "$app_out" --no-config-hash >/dev/null 2>/dev/null; then
          if [[ "$required" == "true" ]]; then die "Screen Time snapshot failed: $name"; fi
          emit_app_status "$name" "$kind" omitted-export-failed "$consistency" "$required" ""
          continue
        fi
        ;;
      codex-lb | sqlite)
        local db_name
        db_name="store.db"
        if [[ "$kind" == "sqlite" ]]; then db_name="database.sqlite"; fi
        database="$(canonical_existing "$database")" || {
          if [[ "$required" == "true" ]]; then die "SQLite source is unavailable: $name"; fi
          emit_app_status "$name" "$kind" omitted-unavailable "$consistency" "$required" ""
          continue
        }
        mkdir "$app_out"
        sqlite_online_backup "$database" "$app_out/$db_name"
        ;;
      custom)
        [[ -n "$command" && "$command" == /* && -x "$command" ]] ||
          die 'custom application command must be an absolute executable'
        mkdir "$app_out"
        local custom_args=()
        local arg_count arg_index
        arg_count="$(jq -er ".applications[$index].args | length" "$applications_file")" || arg_count=0
        for (( arg_index = 0; arg_index < arg_count; arg_index++ )); do
          custom_args+=("$(jq -er ".applications[$index].args[$arg_index]" "$applications_file")")
        done
        # No shell, no upstream app modification. Hook output is not logged.
        if ! (cd "$app_out" && "$command" "${custom_args[@]}") >/dev/null 2>/dev/null; then
          if [[ "$required" == "true" ]]; then die "custom application hook failed: $name"; fi
          emit_app_status "$name" "$kind" omitted-export-failed "$consistency" "$required" ""
          continue
        fi
        if [[ -n "$output" ]]; then
          [[ "$output" != /* && "$output" != *..* ]] || die 'custom output must stay in staging'
          [[ -e "$app_out/$output" ]] || die 'custom hook did not create output'
        fi
        ;;
      flatpak | manual-export | filesystem)
        local manual_source
        manual_source="$(canonical_existing "$source")" || {
          if [[ "$required" == "true" ]]; then die "application source is unavailable: $name"; fi
          emit_app_status "$name" "$kind" omitted-unavailable "$consistency" "$required" ""
          continue
        }
        if [[ "$consistency" == "manual-export" ]]; then
          # The selected source must already be a safe, application-consistent
          # export. Do not infer that an app data directory is safe to copy.
          [[ "$(jq -r ".applications[$index] | if .sourceIsExport == null then false else .sourceIsExport end" "$applications_file")" == "true" ]] ||
            die 'manual-export source must be marked sourceIsExport=true'
        fi
        mkdir "$app_out"
        if [[ -f "$manual_source" ]]; then
          cp -- "$manual_source" "$app_out/$(basename "$manual_source")"
        else
          cp -a -- "$manual_source/." "$app_out/"
        fi
        ;;
      *)
        if [[ "$required" == "true" ]]; then die "unknown application kind: $kind"; fi
        emit_app_status "$name" "$kind" omitted-unknown-kind "$consistency" "$required" ""
        continue
        ;;
    esac

    [[ -e "$app_out" ]] || die 'application hook did not produce staged output'
    emit_app_status "$name" "$kind" exported "$consistency" "$required" "applications/$name"
  done

  applications_output="$app_status_json"
  printf '%s\n' "$applications_output" >"$root/applications-status.json"
  chmod 0600 "$root/applications-status.json"
  jq -n --argjson applications "$applications_output" '{schema:1,applications:$applications}' \
    >"$root/snapshot-manifest.json"
  chmod 0600 "$root/snapshot-manifest.json"
}

if [[ "$mode" == "prepare" ]]; then
  mkdir -p "$staging_root"
  stage="$(mktemp -d "$staging_root/run.XXXXXX")"
  chmod 0700 "$stage"
  prepare_applications "$stage"
  printf '%s\n' "$stage"
  exit 0
fi

# backup mode: always clean only our own staging tree, including interruption.
[[ "$mode" == "backup" ]] || die 'invalid mode'
[[ -n "$data" && -x "$data" ]] || die 'data executable is required'
stage=""
cleanup_stage() {
  if [[ -n "$stage" && "$stage" == "$staging_root"/run.* && ! -L "$stage" && -d "$stage" ]]; then
    rm -rf -- "$stage"
  fi
}
trap cleanup_stage EXIT
trap 'cleanup_stage; exit 130' INT
trap 'cleanup_stage; exit 143' TERM

stage="$(mktemp -d "$staging_root/run.XXXXXX")"
chmod 0700 "$stage"
prepare_applications "$stage"

# Append only staged outputs. Unavailable optional apps are omitted and listed.
# Staged app outputs are required if their app was required; data.sh rechecks.
app_args=()
while IFS= read -r output; do
  app_args+=("$stage/$output")
done < <(jq -r '.applications[] | select(.status == "exported") | .output // empty' \
  "$stage/snapshot-manifest.json")

# Fail if no application output and no ordinary source was supplied.
"$data" backup "${original_args[@]}" "${app_args[@]}"
