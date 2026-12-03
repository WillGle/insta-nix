#!/usr/bin/env bash
set -euo pipefail

# Test double for uv and npm. It records every argv and persists synthetic
# state under FAKE_DEVELOPER_STATE only. It never touches a real prefix.
state="${FAKE_DEVELOPER_STATE:?}"
log="${FAKE_DEVELOPER_LOG:?}"
kind="$(basename "$0")"

case "$kind" in
  uv | npm) ;;
  *)
    echo "fake developer manager must be invoked as uv or npm, got: $kind" >&2
    exit 1
    ;;
esac

printf '%s %s\n' "$kind" "$*" >>"$log"
if [ "$kind" = "uv" ]; then
  printf 'uv-env UV_TOOL_DIR=%s UV_TOOL_BIN_DIR=%s\n' \
    "${UV_TOOL_DIR:-}" "${UV_TOOL_BIN_DIR:-}" >>"$log"
fi

fail_network() {
  if [ -f "$state/fail-install" ]; then
    echo "SECRET-INSTALL-MARKER" >&2
    exit 1
  fi
}

write_package() {
  local package="$1"
  local version="$2"
  local prefix="$3"
  local package_dir="$prefix/lib/node_modules/$package"
  mkdir -p "$package_dir" "$prefix/bin"
  printf '{"name":"%s","version":"%s"}\n' "$package" "$version" >"$package_dir/package.json"
  if [ -f "$state/native-ext" ]; then
    printf 'native-fixture\n' >"$package_dir/native.node"
  fi
  local command="${package##*/}"
  printf '#!/bin/sh\nexit 0\n' >"$prefix/bin/$command"
  chmod 755 "$prefix/bin/$command"
}

case "$kind" in
  uv)
    if [ "${1:-}" != "tool" ]; then
      echo "unexpected uv command: $*" >&2
      exit 1
    fi
    case "${2:-}" in
      list)
        if [ -f "$state/uv-tools.tsv" ]; then
          while IFS=$'\t' read -r package version; do
            [ -n "$package" ] || continue
            printf '%s v%s\n' "$package" "$version"
          done <"$state/uv-tools.tsv"
        else
          echo "No tools installed"
        fi
        ;;
      install)
        shift 2
        if [ "${1:-}" = "--force" ]; then
          shift
        fi
        spec="${1:?uv tool install requires a specifier}"
        package="${spec%%==*}"
        version="${spec##*==}"
        fail_network
        mkdir -p "$state" "$UV_TOOL_BIN_DIR"
        {
          if [ -f "$state/uv-tools.tsv" ]; then
            awk -F '\t' -v package="$package" '$1 != package' "$state/uv-tools.tsv" || true
          fi
          printf '%s\t%s\n' "$package" "$version"
        } >"$state/uv-tools.tsv.tmp"
        mv "$state/uv-tools.tsv.tmp" "$state/uv-tools.tsv"
        if [ -f "$state/native-ext" ]; then
          mkdir -p "$UV_TOOL_DIR/$package"
          printf 'native-fixture\n' >"$UV_TOOL_DIR/$package/native.fixture"
        fi
        command="${package##*/}"
        printf '#!/bin/sh\nexit 0\n' >"$UV_TOOL_BIN_DIR/$command"
        chmod 755 "$UV_TOOL_BIN_DIR/$command"
        ;;
      *)
        echo "unexpected uv tool command: $*" >&2
        exit 1
        ;;
    esac
    ;;
  npm)
    if [ "${1:-}" != "install" ]; then
      echo "unexpected npm command: $*" >&2
      exit 1
    fi
    shift
    prefix=""
    spec=""
    while [ "$#" -gt 0 ]; do
      case "$1" in
        --global)
          shift
          ;;
        --prefix)
          prefix="${2:?--prefix requires a value}"
          shift 2
          ;;
        *)
          spec="$1"
          shift
          ;;
      esac
    done
    [ -n "$prefix" ] || {
      echo "npm fixture requires --prefix" >&2
      exit 1
    }
    [ -n "$spec" ] || {
      echo "npm fixture requires a package spec" >&2
      exit 1
    }
    package="${spec%@*}"
    version="${spec##*@}"
    fail_network
    write_package "$package" "$version" "$prefix"
    ;;
esac
