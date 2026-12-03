#!/usr/bin/env bash
# Verify runtime credential files without reading or printing their contents.
set -euo pipefail

manifest="@defaultManifestPath@"
application=""
secret_name=""
status_path=""
json=0
quiet=0

usage() {
  cat <<'EOF'
usage: secret-check [--manifest PATH] [--application NAME | --secret NAME]
                    [--status PATH] [--json] [--quiet]

Checks that declared runtime credentials exist with the expected owner,
group, mode, and non-empty size. File contents are never read. Exit codes:
0 all selected credentials are usable; 3 required credential missing;
4 metadata or file-type mismatch; 5 empty credential; 2 usage/manifest error.
EOF
}

die() {
  printf 'secret-check: %s\n' "$*" >&2
  exit 2
}

while (( $# > 0 )); do
  case "$1" in
    --manifest)
      (( $# >= 2 )) || die '--manifest requires a path'
      manifest="$2"
      shift 2
      ;;
    --application)
      (( $# >= 2 )) || die '--application requires a name'
      application="$2"
      shift 2
      ;;
    --secret)
      (( $# >= 2 )) || die '--secret requires a name'
      secret_name="$2"
      shift 2
      ;;
    --status)
      (( $# >= 2 )) || die '--status requires a path'
      status_path="$2"
      shift 2
      ;;
    --json)
      json=1
      shift
      ;;
    --quiet)
      quiet=1
      shift
      ;;
    --help | -h)
      usage
      exit 0
      ;;
    *)
      usage >&2
      exit 2
      ;;
  esac
done

[[ -r "$manifest" ]] || die "cannot read manifest: $manifest"
jq -e '.schema == 1 and .backend == "sops-nix" and (.secrets | type == "array")' "$manifest" >/dev/null 2>&1 \
  || die "invalid secrets manifest: $manifest"

tmpdir="$(mktemp -d)"
trap 'rm -rf "$tmpdir"' EXIT
results="$tmpdir/results.jsonl"
: > "$results"

selected=0
missing=0
metadata=0
empty=0
filtered=0
[[ -n "$application" || -n "$secret_name" ]] && filtered=1

while IFS=$'\t' read -r name path mode owner group required purpose app; do
  [[ -n "$name" ]] || continue
  if [[ -n "$application" && "$application" != "$app" ]]; then
    continue
  fi
  if [[ -n "$secret_name" && "$secret_name" != "$name" ]]; then
    continue
  fi

  selected=$((selected + 1))
  state="ok"

  if [[ ! -e "$path" ]]; then
    if [[ "$required" == "true" ]]; then
      state="missing"
      missing=1
    else
      state="optional-missing"
    fi
  elif [[ ! -f "$path" ]]; then
    state="not-regular"
    metadata=1
  elif [[ ! -s "$path" ]]; then
    state="empty"
    empty=1
  else
    actual_mode="$(stat -Lc '%a' "$path")"
    actual_mode="$(printf '%04o' "$((8#$actual_mode))")"
    actual_owner="$(stat -Lc '%U' "$path")"
    actual_group="$(stat -Lc '%G' "$path")"
    if [[ "$actual_mode" != "$mode" || "$actual_owner" != "$owner" || "$actual_group" != "$group" ]]; then
      state="metadata"
      metadata=1
    fi
  fi

  jq -cn \
    --arg name "$name" \
    --arg path "$path" \
    --arg purpose "$purpose" \
    --arg application "$app" \
    --arg state "$state" \
    --argjson required "$required" \
    '{name: $name, path: $path, purpose: $purpose, application: $application, required: $required, state: $state}' \
    >> "$results"

  if (( !quiet && !json )); then
    printf '%s (%s): %s\n' "$name" "$app" "$state"
  fi
done < <(jq -r '.secrets[] | [.name, .path, .mode, .owner, .group, (.required | tostring), .purpose, .application] | @tsv' "$manifest")

checked_at="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"

if (( filtered && selected == 0 )); then
  result="error"
  exit_code=2
  if (( json )); then
    jq -cn --arg checkedAt "$checked_at" --arg message "no matching secrets" \
      '{schema: 1, backend: "sops-nix", result: "error", checkedAt: $checkedAt, message: $message, secrets: []}'
  else
    printf 'secret-check: no matching secrets\n' >&2
  fi
  exit "$exit_code"
fi

if (( missing )); then
  result="missing"
  exit_code=3
elif (( metadata )); then
  result="metadata"
  exit_code=4
elif (( empty )); then
  result="empty"
  exit_code=5
else
  result="ok"
  exit_code=0
fi

output="$(jq -s \
  --arg result "$result" \
  --arg checkedAt "$checked_at" \
  '{schema: 1, backend: "sops-nix", result: $result, checkedAt: $checkedAt, secrets: .}' \
  "$results")"

if (( json )); then
  printf '%s\n' "$output"
fi

if [[ -n "$status_path" ]]; then
  status_dir="$(dirname "$status_path")"
  mkdir -p "$status_dir"
  status_tmp="$(mktemp "${status_path}.tmp.XXXXXX")"
  trap 'rm -f "$status_tmp"; rm -rf "$tmpdir"' EXIT
  printf '%s\n' "$output" > "$status_tmp"
  chmod 0644 "$status_tmp"
  mv -f "$status_tmp" "$status_path"
fi

exit "$exit_code"
