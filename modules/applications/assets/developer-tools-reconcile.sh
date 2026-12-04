#!/usr/bin/env bash
set -euo pipefail

# Compiled-in defaults. The manifest, state directory, and user prefix can be
# overridden for tests and recovery.
readonly default_manifest="@defaultManifestPath@"
readonly default_max_attempts="@defaultMaxAttempts@"
readonly default_backoff_seconds="@defaultBackoffSeconds@"

usage() {
  cat <<'EOF'
Usage: developer-tools-reconcile (--plan|--apply|--status) [options]

Reconcile the approved external developer-tool manifest for the current user.
This command always runs as a normal user and installs into a user-owned
prefix. It never uses sudo and never touches system-wide state.

Modes:
  --plan     Report missing tools and version mismatches. Never installs.
  --apply    Install missing approved tools, then verify the result.
  --status   Print the persisted status JSON.

Options:
  --read-only           Do not create state or locks (plan only).
  --manifest PATH       Manifest path (default: @defaultManifestPath@)
  --state-dir PATH      Status and lock directory
  --prefix PATH         User-owned install prefix (default: $HOME/.local)
  --sync-mismatches     Explicitly replace tools whose version differs
  --max-attempts N      Bounded attempts per install (default: @defaultMaxAttempts@)
  --backoff-seconds N   Initial retry delay, doubled up to 60s (default: @defaultBackoffSeconds@)
  -h, --help            Show this help.

Only structured uv/npm package records are accepted. There is no way to put a
shell command, install script, or unversioned package spec in the manifest.
Unmanaged tools in the prefix are never removed.
EOF
}

mode=""
read_only=0
manifest="$default_manifest"
state_dir=""
prefix=""
max_attempts="$default_max_attempts"
backoff_seconds="$default_backoff_seconds"
sync_mismatches=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --plan | --apply | --status)
      if [ -n "$mode" ]; then
        echo "only one of --plan, --apply, --status may be used" >&2
        exit 2
      fi
      mode="${1#--}"
      shift
      ;;
    --read-only) read_only=1; shift ;;
    --manifest)
      if [ "$#" -lt 2 ]; then
        echo "--manifest requires a path" >&2
        exit 2
      fi
      manifest="$2"
      shift 2
      ;;
    --state-dir)
      if [ "$#" -lt 2 ]; then
        echo "--state-dir requires a path" >&2
        exit 2
      fi
      state_dir="$2"
      shift 2
      ;;
    --prefix)
      if [ "$#" -lt 2 ]; then
        echo "--prefix requires a path" >&2
        exit 2
      fi
      prefix="$2"
      shift 2
      ;;
    --sync-mismatches)
      sync_mismatches=1
      shift
      ;;
    --max-attempts)
      if [ "$#" -lt 2 ]; then
        echo "--max-attempts requires a positive integer" >&2
        exit 2
      fi
      max_attempts="$2"
      shift 2
      ;;
    --backoff-seconds)
      if [ "$#" -lt 2 ]; then
        echo "--backoff-seconds requires a non-negative integer" >&2
        exit 2
      fi
      backoff_seconds="$2"
      shift 2
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      echo "unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [ -z "$mode" ]; then
  echo "one of --plan, --apply, or --status is required" >&2
  usage >&2
  exit 2
fi

if [ "$read_only" -eq 1 ] && [ "$mode" != "plan" ]; then
  echo "--read-only requires --plan" >&2
  exit 2
fi

# External tools are user-owned mutable state. A root process must never
# create or replace them in another user's prefix.
if [ "$(id -u)" -eq 0 ]; then
  echo "refusing to manage user-owned developer tools as root; run as the owning user" >&2
  exit 2
fi

if [ -z "$prefix" ]; then
  prefix="${HOME:?HOME is required for the default user prefix}/.local"
fi
if [ -z "$state_dir" ]; then
  state_root="${XDG_STATE_HOME:-${HOME:?HOME is required for the default state directory}/.local/state}"
  state_dir="$state_root/insta-nix/developer-tools"
fi

case "$prefix" in
  /*) ;;
  *)
    echo "--prefix must be an absolute path" >&2
    exit 2
    ;;
esac
case "$state_dir" in
  /*) ;;
  *)
    echo "--state-dir must be an absolute path" >&2
    exit 2
    ;;
esac
case "$max_attempts" in
  '' | *[!0-9]*)
    echo "--max-attempts must be a positive integer" >&2
    exit 2
    ;;
esac
if [ "$max_attempts" -lt 1 ]; then
  echo "--max-attempts must be a positive integer" >&2
  exit 2
fi
case "$backoff_seconds" in
  '' | *[!0-9]*)
    echo "--backoff-seconds must be a non-negative integer" >&2
    exit 2
    ;;
esac

status_file="$state_dir/status.json"
lock_file="$state_dir/lock"

if [ "$mode" = "status" ]; then
  # --status is read-only: it must not create the prefix, state directory, or
  # invoke a package manager.
  if [ -r "$status_file" ]; then
    cat "$status_file"
  else
    printf '{"schema":1,"result":"never-run","missing":[],"mismatches":[],"installed":[],"errors":[]}\n'
  fi
  exit 0
fi

if [ "$read_only" -eq 0 ]; then
  mkdir -p "$state_dir"
  chmod 700 "$state_dir" 2>/dev/null || true
fi

errors=()
installed_json=()
missing_json=()
mismatch_json=()
tool_names=()
declare -A tool_manager=()
declare -A tool_package=()
declare -A tool_version=()
declare -A tool_runtime=()
last_retry_message=""

json_objects() {
  if [ "$#" -eq 0 ]; then
    printf '[]'
  else
    printf '%s\n' "$@" | jq -s '.'
  fi
}

write_status() {
  [ "$read_only" -eq 0 ] || return 0
  local result="$1"
  local exit_code="$2"
  local timestamp
  timestamp="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  jq -n \
    --arg result "$result" \
    --arg manifest "$manifest" \
    --arg prefix "$prefix" \
    --arg timestamp "$timestamp" \
    --argjson exitCode "$exit_code" \
    --argjson installed "$(json_objects "${installed_json[@]}")" \
    --argjson missing "$(json_objects "${missing_json[@]}")" \
    --argjson mismatches "$(json_objects "${mismatch_json[@]}")" \
    --argjson errors "$(json_objects "${errors[@]}")" \
    '{
      schema: 1,
      result: $result,
      exit_code: $exitCode,
      manifest: $manifest,
      prefix: $prefix,
      timestamp: $timestamp,
      installed: $installed,
      missing: $missing,
      mismatches: $mismatches,
      errors: $errors
    }' >"$status_file.tmp"
  mv "$status_file.tmp" "$status_file"
}

fail() {
  local result="$1"
  local exit_code="$2"
  local message="$3"
  errors+=("$(jq -nc --arg message "$message" '$message')")
  write_status "$result" "$exit_code"
  echo "$message" >&2
  exit "$exit_code"
}

resolve_manager() {
  local manager="$1"
  local value=""
  case "$manager" in
    uv) value="${UV_BIN:-$(command -v uv || true)}" ;;
    npm) value="${NPM_BIN:-$(command -v npm || true)}" ;;
  esac
  if [ -z "$value" ]; then
    fail blocked 3 "package manager '$manager' was not found on PATH"
  fi
  printf '%s' "$value"
}

detect_installed_version() {
  local name="$1"
  local manager="${tool_manager[$name]}"
  local package="${tool_package[$name]}"
  local version=""
  case "$manager" in
    uv)
      version="$(
        env \
          "UV_TOOL_DIR=$prefix/share/uv/tools" \
          "UV_TOOL_BIN_DIR=$prefix/bin" \
          "$uv_bin" tool list 2>/dev/null |
          awk -v package="$package" '
            $1 == package {
              candidate = $2
              sub(/^v/, "", candidate)
              if (candidate ~ /^[0-9]/) {
                print candidate
                exit
              }
            }
          ' || true
      )"
      ;;
    npm)
      local package_json="$prefix/lib/node_modules/$package/package.json"
      if [ -r "$package_json" ]; then
        version="$(jq -r '.version // empty' "$package_json" 2>/dev/null || true)"
      fi
      ;;
  esac
  printf '%s' "$version"
}

compute_state() {
  local name manager package expected actual
  installed_json=()
  missing_json=()
  mismatch_json=()
  for name in "${tool_names[@]}"; do
    manager="${tool_manager[$name]}"
    package="${tool_package[$name]}"
    expected="${tool_version[$name]}"
    actual="$(detect_installed_version "$name")"
    if [ -z "$actual" ]; then
      missing_json+=(
        "$(jq -nc \
          --arg name "$name" \
          --arg manager "$manager" \
          --arg package "$package" \
          --arg version "$expected" \
          '{name: $name, manager: $manager, package: $package, version: $version}')"
      )
    elif [ "$actual" = "$expected" ]; then
      installed_json+=(
        "$(jq -nc \
          --arg name "$name" \
          --arg manager "$manager" \
          --arg version "$actual" \
          '{name: $name, manager: $manager, version: $version}')"
      )
    else
      mismatch_json+=(
        "$(jq -nc \
          --arg name "$name" \
          --arg manager "$manager" \
          --arg expected "$expected" \
          --arg actual "$actual" \
          '{name: $name, manager: $manager, expected: $expected, actual: $actual}')"
      )
    fi
  done
}

print_plan() {
  local name
  echo "tools: ${#tool_names[@]}"
  for name in "${tool_names[@]}"; do
    echo "tool: $name ${tool_manager[$name]} ${tool_package[$name]}==${tool_version[$name]} runtime=${tool_runtime[$name]}"
  done
  for entry in "${missing_json[@]}"; do
    echo "missing: $(jq -r '"\(.name) (\(.manager) \(.package)==\(.version))"' <<<"$entry")"
  done
  for entry in "${mismatch_json[@]}"; do
    echo "mismatch: $(jq -r '"\(.name) installed=\(.actual) expected=\(.expected)"' <<<"$entry")"
  done
  echo "summary: installed=${#installed_json[@]} missing=${#missing_json[@]} mismatches=${#mismatch_json[@]}"
}

run_with_retry() {
  local description="$1"
  shift
  local attempt=1
  local delay="$backoff_seconds"
  local rc=0
  last_retry_message=""
  while [ "$attempt" -le "$max_attempts" ]; do
    if "$@" >/dev/null 2>&1; then
      return 0
    else
      rc=$?
    fi
    if [ "$attempt" -lt "$max_attempts" ]; then
      if [ "$delay" -gt 0 ]; then
        sleep "$delay"
      fi
      delay=$((delay * 2))
      if [ "$delay" -gt 60 ]; then
        delay=60
      fi
    fi
    attempt=$((attempt + 1))
  done
  last_retry_message="$description failed after $max_attempts attempt(s) (last exit $rc)"
  return 1
}

install_tool() {
  local name="$1"
  local replace="$2"
  local manager="${tool_manager[$name]}"
  local package="${tool_package[$name]}"
  local version="${tool_version[$name]}"
  local runtime="${tool_runtime[$name]}"
  local -a cmd
  case "$manager" in
    uv)
      cmd=(
        env
        "UV_TOOL_DIR=$prefix/share/uv/tools"
        "UV_TOOL_BIN_DIR=$prefix/bin"
      )
      if [ "$runtime" = "nix" ]; then
        cmd+=(with-nix-runtime)
      fi
      cmd+=("$uv_bin" tool install)
      if [ "$replace" -eq 1 ]; then
        cmd+=(--force)
      fi
      cmd+=("$package==$version")
      ;;
    npm)
      cmd=(env)
      if [ "$runtime" = "nix" ]; then
        cmd+=(with-nix-runtime)
      fi
      cmd+=("$npm_bin" install --global --prefix "$prefix" "$package@$version")
      ;;
  esac
  if ! run_with_retry "install $name" "${cmd[@]}"; then
    fail failed 5 "$last_retry_message"
  fi
}

if [ ! -r "$manifest" ]; then
  fail failed 1 "manifest is not readable: $manifest"
fi
if ! jq -e '.schema == 1 and (.tools | type == "array")' "$manifest" >/dev/null 2>&1; then
  fail failed 1 "manifest is invalid: $manifest"
fi

while IFS=$'\t' read -r name manager package version runtime enable; do
  [ -n "$name" ] || continue
  [ "$enable" = "true" ] || continue
  case "$manager" in
    uv | npm) ;;
    *) fail failed 1 "tool $name has an unsupported manager: $manager" ;;
  esac
  case "$runtime" in
    none | nix) ;;
    *) fail failed 1 "tool $name has an unsupported runtime policy: $runtime" ;;
  esac
  case "$name" in
    '' | *[!a-z0-9._-]* | [!a-z0-9]*)
      fail failed 1 "tool has an invalid name: $name"
      ;;
  esac
  case "$package" in
    '' | *[!A-Za-z0-9@/._-]*)
      fail failed 1 "tool $name has an invalid package: $package"
      ;;
  esac
  if [ "$manager" = "uv" ] && [[ "$package" == */* ]]; then
    fail failed 1 "uv tool $name must use a Python package name: $package"
  fi
  if [ "$manager" = "npm" ] && [[ "$package" == @* && "$package" != */* ]]; then
    fail failed 1 "npm tool $name must use the @scope/name form: $package"
  fi
  case "$version" in
    '' | [!0-9]* | *[!0-9A-Za-z.+_-]*)
      fail failed 1 "tool $name has an invalid exact version: $version"
      ;;
  esac
  if [ -n "${tool_manager[$name]:-}" ]; then
    fail failed 1 "manifest contains duplicate tool names: $name"
  fi
  tool_names+=("$name")
  tool_manager["$name"]="$manager"
  tool_package["$name"]="$package"
  tool_version["$name"]="$version"
  tool_runtime["$name"]="$runtime"
done < <(
  jq -r '.tools[] | [.name // "", .manager // "", .package // "", .version // "", .runtime // "none", (.enable // false)] | @tsv' "$manifest"
)

uv_bin=""
npm_bin=""
for name in "${tool_names[@]}"; do
  case "${tool_manager[$name]}" in
    uv)
      if [ -z "$uv_bin" ]; then
        uv_bin="$(resolve_manager uv)"
      fi
      ;;
    npm)
      if [ -z "$npm_bin" ]; then
        npm_bin="$(resolve_manager npm)"
      fi
      ;;
  esac
  if [ "${tool_runtime[$name]}" = "nix" ] && ! command -v with-nix-runtime >/dev/null 2>&1; then
    fail blocked 3 "tool $name requires with-nix-runtime, which was not found"
  fi
done

if [ "$mode" = "apply" ]; then
  exec 9>"$lock_file"
  if ! flock -n 9; then
    echo "another developer-tools reconciliation is already running" >&2
    exit 6
  fi
fi

compute_state

if [ "$mode" = "plan" ]; then
  print_plan
  if [ "${#missing_json[@]}" -eq 0 ] && [ "${#mismatch_json[@]}" -eq 0 ]; then
    write_status in-sync 0
  else
    write_status planned 0
  fi
  exit 0
fi

# Only apply creates the user-owned install prefix. --plan and --status stay
# read-only apart from the persisted status file.
mkdir -p "$prefix"

if [ "${#mismatch_json[@]}" -gt 0 ] && [ "$sync_mismatches" -eq 0 ]; then
  write_status mismatch 4
  echo "installed tool versions differ from the manifest; pass --sync-mismatches to change them" >&2
  exit 4
fi

for name in "${tool_names[@]}"; do
  actual="$(detect_installed_version "$name")"
  expected="${tool_version[$name]}"
  if [ -z "$actual" ]; then
    install_tool "$name" 0
  elif [ "$actual" != "$expected" ]; then
    install_tool "$name" 1
  fi
done

compute_state

if [ "${#missing_json[@]}" -gt 0 ]; then
  fail failed 5 "approved tools are still missing after apply"
fi
if [ "${#mismatch_json[@]}" -gt 0 ]; then
  write_status mismatch 4
  echo "installed tool versions still differ after apply" >&2
  exit 4
fi

write_status ok 0
echo "result: ok"
echo "installed: ${#installed_json[@]}"
