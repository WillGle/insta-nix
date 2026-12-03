#!/usr/bin/env bash
# Mandatory runtime and Restic smoke checks for the release gate.
#
# Run with the laptop closure on PATH so every tool comes from the validated
# system, for example:
#   system=$(nix build --print-out-paths .#nixosConfigurations.laptop.config.system.build.toplevel)
#   PATH="$system/sw/bin:$PATH" scripts/release-smoke.sh
set -euo pipefail

usage() {
  printf '%s\n' \
    'Usage: release-smoke.sh [--results FILE] [--commit SHA] [--inject-failure ID]' \
    '' \
    'Runs the mandatory runtime, language, and Restic smoke checks.' \
    '' \
    '  --results FILE       write JSON results (default: release-smoke.json)' \
    '  --commit SHA         source commit to record (default: git HEAD or unknown)' \
    '  --inject-failure ID  test-only fixture failure:' \
    '                       restic-byte-compare, cxx-execute, rust-execute, node-execute' \
    '  --help               show this help'
}

die() {
  printf 'error: %s\n' "$*" >&2
  exit 2
}

results="release-smoke.json"
commit=""
inject_failure=""

while (( $# > 0 )); do
  case "$1" in
    --results)
      (( $# >= 2 )) || die '--results requires a path'
      results="$2"
      shift 2
      ;;
    --commit)
      (( $# >= 2 )) || die '--commit requires a SHA'
      commit="$2"
      shift 2
      ;;
    --inject-failure)
      (( $# >= 2 )) || die '--inject-failure requires an ID'
      inject_failure="$2"
      shift 2
      ;;
    --help | -h)
      usage
      exit 0
      ;;
    *)
      die "unknown argument: $1"
      ;;
  esac
done

case "$inject_failure" in
  "" | restic-byte-compare | cxx-execute | rust-execute | node-execute) ;;
  *) die "unknown failure injection: $inject_failure" ;;
esac

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
if [[ -z "$commit" ]]; then
  commit="$(git -C "$repo_root" rev-parse HEAD 2>/dev/null || printf 'unknown')"
fi

umask 077
work="$(mktemp -d "${TMPDIR:-/tmp}/insta-nix-smoke.XXXXXX")" ||
  die 'cannot create a temporary work directory'

# install/data.sh requires a repository on a different filesystem from /.
offroot_base=""
for candidate in /dev/shm "${TMPDIR:-/tmp}" /tmp /run; do
  [[ -d "$candidate" && -w "$candidate" ]] || continue
  if [[ "$(stat -c %d /)" != "$(stat -c %d "$candidate")" ]]; then
    offroot_base="$candidate"
    break
  fi
done
[[ -n "$offroot_base" ]] ||
  die 'cannot find an off-root temporary filesystem for the Restic fixture'
backup_root="$(mktemp -d "$offroot_base/insta-nix-smoke.XXXXXX")" ||
  die "cannot create a temporary backup repository under $offroot_base"

cleanup() {
  if [[ "$work" == "${TMPDIR:-/tmp}"/insta-nix-smoke.* ]]; then
    rm -rf -- "$work"
  fi
  if [[ "$backup_root" == "$offroot_base"/insta-nix-smoke.* ]]; then
    rm -rf -- "$backup_root"
  fi
}
trap cleanup EXIT

log_dir="$work/logs"
mkdir -p -- "$log_dir"
tsv="$work/checks.tsv"
: >"$tsv"
gate_status=0

record() {
  local id="$1" required="$2" status="$3" detail="${4:-}"
  detail="${detail//$'\t'/ }"
  detail="${detail//$'\n'/ }"
  detail="${detail:0:240}"
  printf '%s\t%s\t%s\t%s\n' "$id" "$required" "$status" "$detail" >>"$tsv"
}

run_check() {
  local id="$1" detail_mode="$2"
  shift 2
  local log="$log_dir/$id.log"
  local detail="ok"
  local rc=0
  if "$@" >"$log" 2>&1; then
    if [[ "$detail_mode" == "log" && -s "$log" ]]; then
      detail="$(head -n 1 "$log")"
    fi
    record "$id" true pass "$detail"
  else
    rc=$?
    printf '\n--- %s failed (exit %s) ---\n' "$id" "$rc" >&2
    cat "$log" >&2
    record "$id" true fail "exit $rc"
    gate_status=1
  fi
}

run_required() {
  run_check "$1" log "${@:2}"
}

# Restic output includes the restoring user and hostname. Keep it in the log
# for local debugging but out of the portable result artifact.
run_required_quiet() {
  run_check "$1" quiet "${@:2}"
}

check_tool_paths() {
  local tool path missing=0
  for tool in with-nix-runtime bash python3 node npm uv rustc cargo g++ cc restic cmp mkdir realpath mountpoint stat findmnt lsblk flock jq sha256sum mktemp; do
    path="$(command -v "$tool" 2>/dev/null || true)"
    if [[ -z "$path" ]]; then
      printf '%s: missing\n' "$tool"
      missing=1
      continue
    fi
    path="$(realpath -e -- "$path" 2>/dev/null || true)"
    if [[ "$path" != /nix/store/* ]]; then
      printf '%s: not a Nix store path: %s\n' "$tool" "${path:-unknown}"
      missing=1
    else
      printf '%s: %s\n' "$tool" "$path"
    fi
  done
  return "$missing"
}

check_native_extension() {
  local node include build
  node="$(realpath -e -- "$(command -v node)")"
  include="$(dirname -- "$(dirname -- "$node")")/include/node"
  if [[ ! -f "$include/node_api.h" ]]; then
    printf 'node headers not available under %s\n' "$include"
    return 1
  fi

  build="$work/native-extension"
  mkdir -p -- "$build"
  cat >"$build/addon.c" <<'EOF'
#include <node_api.h>

static napi_value hello(napi_env env, napi_callback_info info) {
  (void)info;
  napi_value result;
  if (napi_create_string_utf8(env, "world", NAPI_AUTO_LENGTH, &result) != napi_ok) {
    return NULL;
  }
  return result;
}

NAPI_MODULE_INIT() {
  napi_value fn;
  if (napi_create_function(env, "hello", NAPI_AUTO_LENGTH, hello, NULL, &fn) != napi_ok) {
    return NULL;
  }
  napi_set_named_property(env, exports, "hello", fn);
  return exports;
}
EOF
  cc -shared -fPIC -I"$include" -o "$build/addon.node" "$build/addon.c"
  node -e '
    const addon = require(process.argv[1]);
    if (addon.hello() !== "world") process.exit(1);
  ' "$build/addon.node"
}

run_required tool-paths check_tool_paths
run_required runtime-loading with-nix-runtime python3 -c 'import ctypes; ctypes.CDLL("libstdc++.so.6")'
run_required python-pip python3 -m pip --version
run_required uv-version uv --version
run_required npm-version npm --version

run_required node-version node --version
if [[ "$inject_failure" == "node-execute" ]]; then
  run_required node-execute node -e 'process.exit(1)'
else
  run_required node-execute node -e 'if (1 + 1 !== 2) process.exit(1)'
fi
run_required native-extension check_native_extension

run_required rustc-version rustc --version
run_required cargo-version cargo --version
if [[ "$inject_failure" == "rust-execute" ]]; then
  printf 'fn main() { std::process::exit(1); }\n' >"$work/check.rs"
else
  printf 'fn main() {}\n' >"$work/check.rs"
fi
run_required rust-compile rustc "$work/check.rs" -o "$work/check-rs"
if [[ -x "$work/check-rs" ]]; then
  run_required rust-execute "$work/check-rs"
else
  record rust-execute true blocked 'rust-compile did not produce a binary'
  gate_status=1
fi

if [[ "$inject_failure" == "cxx-execute" ]]; then
  printf 'int main() { return 1; }\n' >"$work/check.cpp"
else
  printf 'int main() { return 0; }\n' >"$work/check.cpp"
fi
run_required cxx-compile g++ "$work/check.cpp" -o "$work/check"
if [[ -x "$work/check" ]]; then
  run_required cxx-execute "$work/check"
else
  record cxx-execute true blocked 'cxx-compile did not produce a binary'
  gate_status=1
fi

data="$work/data"
password="$work/password"
repository="$backup_root/repository"
restore="$backup_root/restore"
cache="$backup_root/cache"
printf '%s\n' "release-smoke synthetic password $$" >"$password"
printf 'backup sentinel\n' >"$data"
export RESTIC_REPOSITORY="$repository"
export RESTIC_PASSWORD_FILE="$password"
export RESTIC_CACHE_DIR="$cache"
unset RESTIC_PASSWORD
# This tmpfs/off-root fixture is test-only. Production policy still refuses
# tmpfs, root/Vault destinations, missing mounts, and unpinned identities.
export INSTA_NIX_BACKUP_TEST_FIXTURE=1
export INSTA_NIX_BACKUP_LOCK="$work/insta-nix-backup-test.lock"

run_required_quiet restic-init restic init
run_required_quiet restic-backup bash "$repo_root/install/data.sh" backup "$data"
run_required_quiet restic-check bash "$repo_root/install/data.sh" check

snapshot=""
snapshot_log="$log_dir/restic-snapshot-id.log"
if snapshot="$(restic snapshots --json 2>"$snapshot_log" |
  python3 -c 'import json, sys; data = json.load(sys.stdin); print(data[0]["id"])' 2>>"$snapshot_log")"; then
  record restic-snapshot-id true pass "$snapshot"
else
  rc=$?
  printf '\n--- restic-snapshot-id failed (exit %s) ---\n' "$rc" >&2
  cat "$snapshot_log" >&2
  record restic-snapshot-id true fail "exit $rc"
  gate_status=1
fi

if [[ -n "$snapshot" ]]; then
  run_required_quiet restic-restore bash "$repo_root/install/data.sh" restore "$snapshot" "$restore"
  if [[ "$inject_failure" == "restic-byte-compare" && -e "$restore$data" ]]; then
    printf 'corrupt\n' >>"$restore$data"
  fi
  run_required restic-byte-compare cmp "$data" "$restore$data"
else
  record restic-restore true blocked 'no snapshot ID'
  record restic-byte-compare true blocked 'no snapshot ID'
  gate_status=1
fi

write_results() {
  mkdir -p -- "$(dirname -- "$results")"
  python3 - "$tsv" "$results" "$commit" "$inject_failure" <<'PY'
import datetime
import json
import os
import sys

tsv, out, commit, injected = sys.argv[1:5]
checks = []
with open(tsv, encoding="utf-8") as handle:
    for raw in handle:
        raw = raw.rstrip("\n")
        if not raw:
            continue
        check_id, required, status, detail = raw.split("\t", 3)
        checks.append(
            {
                "id": check_id,
                "required": required == "true",
                "status": status,
                "detail": detail,
            }
        )

required = [check for check in checks if check["required"]]
overall = "pass" if required and all(check["status"] == "pass" for check in required) else "fail"
result = {
    "schema": 1,
    "commit": commit,
    "generated_at": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    "overall": overall,
    "injected_failure": injected or None,
    "checks": checks,
}
with open(out, "w", encoding="utf-8") as handle:
    json.dump(result, handle, indent=2)
    handle.write("\n")

print(f"release smoke: {overall.upper()}")
for check in checks:
    print(f"  {check['status'].upper():8} {check['id']}")
print(f"results: {os.path.abspath(out)}")
raise SystemExit(0 if overall == "pass" else 1)
PY
}

if ! write_results; then
  gate_status=1
fi
exit "$gate_status"
