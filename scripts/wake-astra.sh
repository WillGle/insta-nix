#!/usr/bin/env bash
set -euo pipefail

if (( $# != 2 )); then
  printf 'Usage: %s <codex-thread-uuid> <absolute-report-path>\n' "${0##*/}" >&2
  exit 64
fi

thread=$1
report=$2
uuid_re='^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'

if [[ ! $thread =~ $uuid_re ]]; then
  printf 'wake-astra: invalid Codex thread UUID: %s\n' "$thread" >&2
  exit 64
fi

if [[ $report != /* || ! -f $report || ! -r $report ]]; then
  printf 'wake-astra: report must be an absolute, readable file: %s\n' "$report" >&2
  exit 66
fi

if ! command -v codex >/dev/null 2>&1; then
  printf 'wake-astra: codex executable not found\n' >&2
  exit 127
fi

prompt="The OpenCode worker exited. Review the milestone report at $report, the relevant diff and validation evidence. Identify incomplete work or worker failure and coordinate follow-up under the existing lane assignments."
exec codex exec resume --model gpt-6.2-astra "$thread" "$prompt"
