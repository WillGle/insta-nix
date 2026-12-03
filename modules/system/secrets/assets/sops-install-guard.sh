#!/usr/bin/env bash
# Run sops-install-secrets without letting a missing bootstrap key or a
# decryption failure abort unrelated boot. Only status and exit-code metadata
# are recorded; command output is discarded so no secret material can leak.
set -euo pipefail

key_file=""
manifest=""
status_path=""
sops_install=""

usage() {
  cat <<'EOF'
usage: sops-install-guard --key-file PATH --manifest PATH --status PATH
                          --sops-install PATH

Exit status is 0 for ready, blocked, and failed provision attempts so the
boot transaction can continue. Consumers must gate their own operation with
secret-check. Usage errors exit 2.
EOF
}

die() {
  printf 'sops-install-guard: %s\n' "$*" >&2
  exit 2
}

while (( $# > 0 )); do
  case "$1" in
    --key-file)
      (( $# >= 2 )) || die '--key-file requires a path'
      key_file="$2"
      shift 2
      ;;
    --manifest)
      (( $# >= 2 )) || die '--manifest requires a path'
      manifest="$2"
      shift 2
      ;;
    --status)
      (( $# >= 2 )) || die '--status requires a path'
      status_path="$2"
      shift 2
      ;;
    --sops-install)
      (( $# >= 2 )) || die '--sops-install requires a path'
      sops_install="$2"
      shift 2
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

[[ -n "$key_file" && -n "$manifest" && -n "$status_path" && -n "$sops_install" ]] || {
  usage >&2
  exit 2
}

status_dir="$(dirname "$status_path")"
if ! mkdir -p "$status_dir"; then
  printf 'sops-install-guard: cannot create status directory\n' >&2
  exit 0
fi

write_status() {
  local result="$1"
  local reason="$2"
  local exit_code="$3"
  local checked_at tmp

  checked_at="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
  tmp="$(mktemp "${status_path}.tmp.XXXXXX")" || return 1
  if ! jq -n \
    --arg result "$result" \
    --arg reason "$reason" \
    --arg checkedAt "$checked_at" \
    --arg keyFile "$key_file" \
    --arg manifest "$manifest" \
    --argjson exitCode "$exit_code" \
    '{schema: 1, backend: "sops-nix", result: $result, reason: $reason, checkedAt: $checkedAt, keyFile: $keyFile, manifest: $manifest, exitCode: $exitCode}' \
    > "$tmp"; then
    rm -f "$tmp"
    return 1
  fi
  chmod 0644 "$tmp"
  mv -f "$tmp" "$status_path"
}

finish() {
  local result="$1"
  local reason="$2"
  local exit_code="$3"
  if ! write_status "$result" "$reason" "$exit_code"; then
    printf 'sops-install-guard: cannot write status\n' >&2
  fi
  exit 0
}

if [[ ! -e "$key_file" ]]; then
  finish "blocked" "age key file is missing" "null"
fi

if [[ ! -f "$key_file" || ! -r "$key_file" || ! -s "$key_file" ]]; then
  finish "blocked" "age key file is unreadable or empty" "null"
fi

key_mode="$(stat -Lc '%a' "$key_file")"
key_mode="$(printf '%04o' "$((8#$key_mode))")"
if (( (8#$key_mode & 077) != 0 )); then
  finish "blocked" "age key permissions grant group or other access" "null"
fi

if [[ ! -r "$manifest" ]]; then
  finish "blocked" "sops manifest is missing or unreadable" "null"
fi

if [[ ! -x "$sops_install" ]]; then
  finish "blocked" "sops-install-secrets is not executable" "null"
fi

# Output is intentionally discarded. sops-install-secrets should not print
# plaintext, but treating its output as untrusted keeps synthetic marker tests
# and future upstream changes from leaking into logs.
if "$sops_install" "$manifest" >/dev/null 2>&1; then
  finish "ready" "secrets provisioned" 0
else
  finish "failed" "sops-install-secrets failed" "$?"
fi
