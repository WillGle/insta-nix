#!/usr/bin/env bash
# Fake curl/df used by the llm-pull manifest tests.
#
# Behaviour is driven by environment variables set by the test harness:
#   FAKE_HF_ROOT         fixture directory containing metadata.json and files/
#   FAKE_HF_LOG          file that records completed payload downloads
#   FAKE_HF_CORRUPT      payload path (or "all") to corrupt after writing
#   FAKE_HF_FAIL         payload path whose download should fail
#   FAKE_HF_METADATA_FAIL  if "1", metadata requests fail
#   FAKE_HF_DELAY        seconds to sleep before writing a payload
#   FAKE_DF_AVAILABLE    available bytes reported by the fake df
#   FAKE_DF_FAIL         if "1", df fails
set -euo pipefail

prog="$(basename -- "$0")"

fake_df() {
  local probe="${*: -1}"

  if [ "${FAKE_DF_FAIL:-0}" = 1 ]; then
    echo "fake-df: cannot read $probe" >&2
    exit 1
  fi
  if [ -z "$probe" ]; then
    echo "fake-df: missing path" >&2
    exit 2
  fi
  printf 'Filesystem 1024-blocks Used Available Capacity Mounted on\n'
  printf 'fake 1000 0 %s 1%% /\n' "${FAKE_DF_AVAILABLE:-999999999}"
}

fake_curl() {
  local out=""
  local url=""
  local resume=0
  local path
  local src
  local offset=0
  local src_size

  while [ "$#" -gt 0 ]; do
    case "$1" in
      -o)
        out="${2:-}"
        shift 2
        ;;
      -C)
        if [ "${2:-}" = "-" ]; then
          resume=1
        fi
        shift 2
        ;;
      --retry)
        shift 2
        ;;
      --)
        shift
        ;;
      -*)
        shift
        ;;
      *)
        url="$1"
        shift
        ;;
    esac
  done

  [ -n "$url" ] || exit 2

  if [[ "$url" == https://huggingface.co/api/models/* ]]; then
    if [ "${FAKE_HF_METADATA_FAIL:-0}" = 1 ]; then
      exit 22
    fi
    cat "${FAKE_HF_ROOT:?}/metadata.json"
    exit 0
  fi

  if [[ ! "$url" =~ ^https://huggingface\.co/[^/]+/[^/]+/resolve/[^/]+/(.*)$ ]]; then
    echo "fake-curl: unexpected url: $url" >&2
    exit 22
  fi
  path="${BASH_REMATCH[1]}"
  path="${path//%20/ }"
  src="${FAKE_HF_ROOT:?}/files/$path"
  [ -f "$src" ] || {
    echo "fake-curl: missing payload: $path" >&2
    exit 22
  }
  if [ "${FAKE_HF_FAIL:-}" = "$path" ]; then
    echo "fake-curl: injected failure for $path" >&2
    exit 56
  fi
  if [ "${FAKE_HF_DELAY:-0}" != 0 ]; then
    sleep "$FAKE_HF_DELAY"
  fi

  [ -n "$out" ] || {
    echo "fake-curl: missing -o" >&2
    exit 2
  }
  mkdir -p -- "$(dirname -- "$out")"
  src_size="$(stat -c %s -- "$src")"
  if [ "$resume" = 1 ] && [ -f "$out" ]; then
    offset="$(stat -c %s -- "$out")"
    if [ "$offset" -gt "$src_size" ]; then
      echo "fake-curl: range not satisfiable for $path" >&2
      exit 33
    fi
  fi
  if [ "$offset" -eq "$src_size" ]; then
    if [ "$offset" -eq 0 ]; then
      : >"$out"
    fi
  elif [ "$offset" -gt 0 ]; then
    tail -c "+$((offset + 1))" "$src" >>"$out"
  else
    cat "$src" >"$out"
  fi

  if [ "${FAKE_HF_CORRUPT:-}" = "$path" ] || [ "${FAKE_HF_CORRUPT:-}" = all ]; then
    printf 'X' | dd of="$out" bs=1 seek=0 conv=notrunc status=none
  fi

  printf 'download %s offset=%s\n' "$path" "$offset" >>"${FAKE_HF_LOG:?}"
}

case "$prog" in
  curl) fake_curl "$@" ;;
  df) fake_df "$@" ;;
  *)
    echo "fake-hf: unknown executable name: $prog" >&2
    exit 2
    ;;
esac
