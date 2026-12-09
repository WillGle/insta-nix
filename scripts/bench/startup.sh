#!/usr/bin/env bash
# Measure interactive startup with hyperfine and write a local JSON result.
# Keep the default baseline in docs/guides/HARDWARE_BENCHMARK.md current.
set -euo pipefail

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)"
cd -- "$repo_root"

runs=10
warmup=3
output=results/startup.json

usage() {
  cat <<'EOF'
Usage: startup.sh [options]

Measure interactive shell and editor startup with hyperfine.

Options:
  --runs N        measured runs per command (default: 10)
  --warmup N      warmup runs per command (default: 3)
  --output FILE   write hyperfine JSON to FILE (default: results/startup.json)
  -h, --help      show this help
EOF
}

die() {
  printf 'startup.sh: %s\n' "$*" >&2
  exit 2
}

positive_integer() {
  local name="$1" value="$2"
  [[ "$value" =~ ^[1-9][0-9]*$ ]] || die "$name must be a positive integer"
}

while (($# > 0)); do
  case "$1" in
    --runs)
      (($# >= 2)) || die '--runs needs a value'
      runs="$2"
      shift 2
      ;;
    --warmup)
      (($# >= 2)) || die '--warmup needs a value'
      warmup="$2"
      shift 2
      ;;
    --output)
      (($# >= 2)) || die '--output needs a path'
      output="$2"
      shift 2
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      die "unknown option: $1"
      ;;
  esac
done

positive_integer runs "$runs"
positive_integer warmup "$warmup"
[[ -n "$output" ]] || die '--output must not be empty'

for command in hyperfine fish nvim; do
  command -v "$command" >/dev/null 2>&1 ||
    die "$command is required; enter nix develop or install it"
done

mkdir -p -- "$(dirname -- "$output")"

hyperfine --warmup "$warmup" --runs "$runs" \
  --command-name 'fish -i' 'fish -i -c exit' \
  --command-name 'nvim' 'nvim --headless +qa' \
  --export-json "$output"

printf 'startup results: %s\n' "$output"
