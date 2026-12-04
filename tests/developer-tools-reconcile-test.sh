#!/usr/bin/env bash
set -euo pipefail

reconciler="${RECONCILER:?RECONCILER is required}"
fake_uv="${FAKE_UV:?FAKE_UV is required}"
fake_npm="${FAKE_NPM:?FAKE_NPM is required}"
production_manifest="${PRODUCTION_MANIFEST:?PRODUCTION_MANIFEST is required}"
bash_path="$(command -v bash)"

# The reconciler never invokes a real package manager or the real runtime
# helper during tests.
base_path="$PATH"

work_root="$(mktemp -d)"
trap 'rm -rf "$work_root"' EXIT

case_name=""
case_dir=""
manifest=""
state_dir=""
prefix=""

die() {
  echo "FAIL: $*" >&2
  exit 1
}

assert_eq() {
  local actual="$1"
  local expected="$2"
  local message="$3"
  if [ "$actual" != "$expected" ]; then
    die "$message (expected '$expected', got '$actual')"
  fi
}

assert_contains() {
  local file="$1"
  local needle="$2"
  if ! grep -Fq -- "$needle" "$file"; then
    die "expected '$needle' in $file"
  fi
}

assert_not_contains() {
  local file="$1"
  local needle="$2"
  if grep -Fq -- "$needle" "$file"; then
    die "did not expect '$needle' in $file"
  fi
}

assert_count() {
  local file="$1"
  local needle="$2"
  local expected="$3"
  local actual
  actual="$(grep -Fc -- "$needle" "$file" || true)"
  assert_eq "$actual" "$expected" "count of '$needle' in $file"
}

assert_no_secret() {
  local marker="$1"
  if grep -R -Fq -- "$marker" "$case_dir"; then
    die "secret marker '$marker' leaked into $case_dir"
  fi
}

new_case() {
  case_name="$1"
  case_dir="$work_root/$case_name"
  mkdir -p "$case_dir/fake" "$case_dir/bin"
  : >"$case_dir/log"
  : >"$case_dir/runtime.log"
  : >"$case_dir/sudo.log"
  manifest="$case_dir/manifest.json"
  state_dir="$case_dir/state"
  prefix="$case_dir/prefix"

  cat >"$case_dir/bin/with-nix-runtime" <<EOF
#!$bash_path
printf '%s\\n' "\$*" >>"$case_dir/runtime.log"
exec "\$@"
EOF
  chmod 755 "$case_dir/bin/with-nix-runtime"

  cat >"$case_dir/bin/sudo" <<EOF
#!$bash_path
printf '%s\\n' "\$*" >>"$case_dir/sudo.log"
exit 99
EOF
  chmod 755 "$case_dir/bin/sudo"

  export PATH="$case_dir/bin:$(dirname "$fake_uv"):$(dirname "$fake_npm"):$base_path"
  export FAKE_DEVELOPER_STATE="$case_dir/fake"
  export FAKE_DEVELOPER_LOG="$case_dir/log"
  export UV_BIN="$fake_uv"
  export NPM_BIN="$fake_npm"
}

write_manifest() {
  local tools="$1"
  jq -n --argjson tools "$tools" '{ schema: 1, tools: $tools }' >"$manifest"
}

run_command_expect() {
  local expected="$1"
  shift
  local rc=0
  set +e
  "$@" >"$case_dir/stdout" 2>"$case_dir/stderr"
  rc=$?
  set -e
  if [ "$rc" -ne "$expected" ]; then
    echo "FAIL: expected exit $expected, got $rc for: $*" >&2
    cat "$case_dir/stdout" >&2 || true
    cat "$case_dir/stderr" >&2 || true
    exit 1
  fi
}

run_expect() {
  local expected="$1"
  shift
  run_command_expect "$expected" "$reconciler" "$@"
}

status_field() {
  jq -r "$1" "$state_dir/status.json"
}

install_count() {
  local manager="$1"
  case "$manager" in
    uv) grep -Fc -- "uv tool install" "$case_dir/log" || true ;;
    npm) grep -Fc -- "npm install" "$case_dir/log" || true ;;
    *) die "unknown manager for install_count: $manager" ;;
  esac
}

uv_tool='[{"name":"ruff","manager":"uv","package":"ruff","version":"0.6.9","runtime":"none","enable":true}]'
npm_tool='[{"name":"cli","manager":"npm","package":"@fixture/cli","version":"3.3.3","runtime":"none","enable":true}]'

# 1. An empty manifest plans and applies without any package-manager activity.
new_case empty-plan
write_manifest '[]'
run_expect 0 --plan --read-only --manifest "$manifest" --state-dir "$case_dir/readonly-state" --prefix "$prefix"
[ ! -e "$case_dir/readonly-state" ] || die "read-only plan created state"
run_expect 2 --apply --read-only --manifest "$manifest" --state-dir "$case_dir/readonly-state" --prefix "$prefix"
run_expect 0 --plan --manifest "$manifest" --state-dir "$state_dir" --prefix "$prefix"
assert_contains "$case_dir/stdout" "tools: 0"
assert_eq "$(status_field '.result')" "in-sync" "empty plan status"
assert_eq "$(wc -l <"$case_dir/log")" "0" "empty plan must not invoke a manager"
[ ! -e "$prefix" ] || die "plan created the install prefix"

# 2. Applying an empty manifest is a no-op and a second run is also a no-op.
new_case empty-apply
write_manifest '[]'
run_expect 0 --apply --manifest "$manifest" --state-dir "$state_dir" --prefix "$prefix"
assert_eq "$(status_field '.result')" "ok" "empty apply status"
assert_eq "$(status_field '.installed | length')" "0" "empty apply installed count"
first_lines="$(wc -l <"$case_dir/log")"
run_expect 0 --apply --manifest "$manifest" --state-dir "$state_dir" --prefix "$prefix"
assert_eq "$(wc -l <"$case_dir/log")" "$first_lines" "empty second apply invoked a manager"

# 3. Plan reports a missing uv tool without a default prefix; apply installs it
#    into the scoped uv directories and a second run is a no-op.
new_case missing-uv
write_manifest "$uv_tool"
run_expect 0 --plan --manifest "$manifest" --state-dir "$state_dir" --prefix "$prefix"
assert_contains "$case_dir/stdout" "missing: ruff (uv ruff==0.6.9)"
assert_eq "$(status_field '.missing | length')" "1" "uv plan missing count"
assert_eq "$(install_count uv)" "0" "uv plan installed"
[ ! -e "$prefix" ] || die "uv plan created the install prefix"
run_expect 0 --apply --manifest "$manifest" --state-dir "$state_dir" --prefix "$prefix"
assert_contains "$case_dir/log" "uv tool install ruff==0.6.9"
assert_contains "$case_dir/log" "uv-env UV_TOOL_DIR=$prefix/share/uv/tools UV_TOOL_BIN_DIR=$prefix/bin"
assert_eq "$(status_field '.result')" "ok" "uv apply status"
assert_eq "$(status_field '.installed | length')" "1" "uv apply installed count"
[ -x "$prefix/bin/ruff" ] || die "uv install did not expose a stable command path"
first_installs="$(install_count uv)"
run_expect 0 --apply --manifest "$manifest" --state-dir "$state_dir" --prefix "$prefix"
assert_eq "$(install_count uv)" "$first_installs" "uv second apply installed again"
assert_eq "$(wc -l <"$case_dir/runtime.log")" "0" "uv runtime=none invoked with-nix-runtime"

# 4. npm tools use an explicit user prefix, including scoped package names.
new_case missing-npm
write_manifest "$npm_tool"
run_expect 0 --apply --manifest "$manifest" --state-dir "$state_dir" --prefix "$prefix"
assert_contains "$case_dir/log" "npm install --global --prefix $prefix @fixture/cli@3.3.3"
assert_eq "$(jq -r '.version' "$prefix/lib/node_modules/@fixture/cli/package.json")" "3.3.3" "npm package version"
[ -x "$prefix/bin/cli" ] || die "npm install did not expose a stable command path"
first_installs="$(install_count npm)"
run_expect 0 --apply --manifest "$manifest" --state-dir "$state_dir" --prefix "$prefix"
assert_eq "$(install_count npm)" "$first_installs" "npm second apply installed again"
assert_eq "$(status_field '.result')" "ok" "npm apply status"

# 5. A uv version mismatch is reported and only changed with explicit sync.
new_case mismatch-uv
write_manifest "$uv_tool"
printf 'ruff\t9.9.9\n' >"$case_dir/fake/uv-tools.tsv"
run_expect 0 --plan --manifest "$manifest" --state-dir "$state_dir" --prefix "$prefix"
assert_contains "$case_dir/stdout" "mismatch: ruff installed=9.9.9 expected=0.6.9"
assert_eq "$(status_field '.mismatches | length')" "1" "uv mismatch plan count"
run_expect 4 --apply --manifest "$manifest" --state-dir "$state_dir" --prefix "$prefix"
assert_eq "$(install_count uv)" "0" "uv mismatch changed without sync"
assert_eq "$(status_field '.result')" "mismatch" "uv mismatch status"
assert_eq "$(status_field '.exit_code')" "4" "uv mismatch exit code"
run_expect 0 --apply --sync-mismatches --manifest "$manifest" --state-dir "$state_dir" --prefix "$prefix"
assert_contains "$case_dir/log" "uv tool install --force ruff==0.6.9"
assert_eq "$(status_field '.result')" "ok" "uv sync status"
assert_eq "$(awk -F '\t' '$1 == "ruff" { print $2 }' "$case_dir/fake/uv-tools.tsv")" "0.6.9" "uv synced version"

# 6. An npm version mismatch follows the same explicit-sync rule.
new_case mismatch-npm
write_manifest "$npm_tool"
mkdir -p "$prefix/lib/node_modules/@fixture/cli" "$prefix/bin"
printf '{"name":"@fixture/cli","version":"9.9.9"}\n' >"$prefix/lib/node_modules/@fixture/cli/package.json"
run_expect 4 --apply --manifest "$manifest" --state-dir "$state_dir" --prefix "$prefix"
assert_eq "$(install_count npm)" "0" "npm mismatch changed without sync"
assert_eq "$(jq -r '.version' "$prefix/lib/node_modules/@fixture/cli/package.json")" "9.9.9" "npm mismatch retained"
run_expect 0 --apply --sync-mismatches --manifest "$manifest" --state-dir "$state_dir" --prefix "$prefix"
assert_eq "$(jq -r '.version' "$prefix/lib/node_modules/@fixture/cli/package.json")" "3.3.3" "npm synced version"

# 7. Install failures are retried a bounded number of times and recorded
#    without leaking package-manager output into status.
new_case network-failure
write_manifest "$uv_tool"
touch "$case_dir/fake/fail-install"
run_expect 5 --apply --manifest "$manifest" --state-dir "$state_dir" --prefix "$prefix" \
  --max-attempts 2 --backoff-seconds 0
assert_eq "$(install_count uv)" "2" "bounded uv install attempts"
assert_eq "$(status_field '.result')" "failed" "uv network failure result"
assert_eq "$(status_field '.exit_code')" "5" "uv network failure exit code"
assert_eq "$(status_field '.errors | length')" "1" "uv network failure error count"
assert_no_secret "SECRET-INSTALL-MARKER"

# 8. A missing package manager blocks the run without falling back to a global
#    install or privilege escalation.
new_case missing-manager
write_manifest "$uv_tool"
run_command_expect 3 env -u UV_BIN -u NPM_BIN PATH=/nonexistent \
  "$reconciler" --apply --manifest "$manifest" --state-dir "$state_dir" --prefix "$prefix"
assert_eq "$(status_field '.result')" "blocked" "missing uv result"
assert_eq "$(status_field '.exit_code')" "3" "missing uv exit code"
assert_eq "$(wc -l <"$case_dir/log")" "0" "missing uv invoked a manager"
[ ! -s "$case_dir/sudo.log" ] || die "missing uv attempted privilege escalation"

# 9. Apply uses only user-owned paths and never invokes sudo. The source keeps
#    a root guard even though the build sandbox cannot run as root.
new_case no-privilege
write_manifest "$uv_tool"
run_expect 0 --apply --manifest "$manifest" --state-dir "$state_dir" --prefix "$prefix"
assert_not_contains "$case_dir/log" "sudo"
[ ! -s "$case_dir/sudo.log" ] || die "reconciler invoked sudo"
assert_contains "$reconciler" "refusing to manage user-owned developer tools as root"
case "$prefix" in
  "$case_dir"/*) ;;
  *) die "uv prefix escaped the test-owned directory: $prefix" ;;
esac
case "$state_dir" in
  "$case_dir"/*) ;;
  *) die "state directory escaped the test-owned directory: $state_dir" ;;
esac
assert_not_contains "$case_dir/log" "/root"

# 10. with-nix-runtime is applied only when a tool explicitly requests it.
new_case scoped-runtime
write_manifest '[{"name":"ruff","manager":"uv","package":"ruff","version":"0.6.9","runtime":"nix","enable":true}]'
run_expect 0 --apply --manifest "$manifest" --state-dir "$state_dir" --prefix "$prefix"
assert_contains "$case_dir/runtime.log" "tool install ruff==0.6.9"
assert_contains "$case_dir/log" "uv tool install ruff==0.6.9"

# 11. A native-extension fixture installs into the scoped prefix and a second
#    run remains a no-op.
new_case native-extension
write_manifest "$npm_tool"
touch "$case_dir/fake/native-ext"
run_expect 0 --apply --manifest "$manifest" --state-dir "$state_dir" --prefix "$prefix"
[ -f "$prefix/lib/node_modules/@fixture/cli/native.node" ] ||
  die "native-extension fixture was not installed"
first_installs="$(install_count npm)"
run_expect 0 --apply --manifest "$manifest" --state-dir "$state_dir" --prefix "$prefix"
assert_eq "$(install_count npm)" "$first_installs" "native-extension second apply installed again"

# 12. --status is read-only and reports never-run before the first apply.
new_case status-command
write_manifest "$uv_tool"
run_expect 0 --status --manifest "$manifest" --state-dir "$state_dir" --prefix "$prefix"
assert_eq "$(jq -r '.result' "$case_dir/stdout")" "never-run" "initial status result"
[ ! -e "$state_dir" ] || die "status created the state directory"
[ ! -e "$prefix" ] || die "status created the install prefix"
assert_eq "$(wc -l <"$case_dir/log")" "0" "status invoked a manager"
run_expect 0 --apply --manifest "$manifest" --state-dir "$state_dir" --prefix "$prefix"
log_before="$(wc -l <"$case_dir/log")"
run_expect 0 --status --manifest "$manifest" --state-dir "$state_dir" --prefix "$prefix"
assert_eq "$(wc -l <"$case_dir/log")" "$log_before" "status invoked a manager after apply"
assert_eq "$(jq -r '.result' "$case_dir/stdout")" "ok" "status result after apply"

# 13. Concurrent applies are locked out with a clear exit status.
new_case lock
write_manifest "$uv_tool"
mkdir -p "$state_dir"
(
  flock "$state_dir/lock" bash -c 'touch "$1/ready"; sleep 2' _ "$state_dir"
) &
holder=$!
for _ in $(seq 1 100); do
  [ -e "$state_dir/ready" ] && break
  sleep 0.05
done
[ -e "$state_dir/ready" ] || die "lock holder did not start"
run_expect 6 --apply --manifest "$manifest" --state-dir "$state_dir" --prefix "$prefix"
wait "$holder"
run_expect 0 --apply --manifest "$manifest" --state-dir "$state_dir" --prefix "$prefix"

# 14. An invalid or unsafe manifest fails closed. Unknown fields are ignored,
#     so a manifest can never carry an arbitrary command.
new_case invalid-manifest
printf '{}\n' >"$manifest"
run_expect 1 --plan --manifest "$manifest" --state-dir "$state_dir" --prefix "$prefix"
assert_eq "$(status_field '.result')" "failed" "invalid manifest result"
write_manifest '[{"name":"bad","manager":"shell","package":"bad","version":"1.0.0","runtime":"none","enable":true}]'
run_expect 1 --apply --manifest "$manifest" --state-dir "$state_dir" --prefix "$prefix"
assert_contains "$case_dir/stderr" "unsupported manager"
write_manifest '[{"name":"bad","manager":"uv","package":"../evil","version":"1.0.0","runtime":"none","enable":true}]'
run_expect 1 --apply --manifest "$manifest" --state-dir "$state_dir" --prefix "$prefix"
assert_contains "$case_dir/stderr" "Python package name"
write_manifest '[{"name":"bad","manager":"uv","package":"bad","version":"latest","runtime":"none","enable":true}]'
run_expect 1 --apply --manifest "$manifest" --state-dir "$state_dir" --prefix "$prefix"
assert_contains "$case_dir/stderr" "invalid exact version"
write_manifest '[{"name":"dup","manager":"uv","package":"dup","version":"1.0.0","runtime":"none","enable":true},{"name":"dup","manager":"uv","package":"dup","version":"1.0.0","runtime":"none","enable":true}]'
run_expect 1 --apply --manifest "$manifest" --state-dir "$state_dir" --prefix "$prefix"
assert_contains "$case_dir/stderr" "duplicate tool names"
marker="$case_dir/command-ran"
write_manifest "[{\"name\":\"safe\",\"manager\":\"uv\",\"package\":\"safe\",\"version\":\"1.0.0\",\"runtime\":\"none\",\"enable\":true,\"command\":\"touch $marker\"}]"
run_expect 0 --apply --manifest "$manifest" --state-dir "$state_dir" --prefix "$prefix"
[ ! -e "$marker" ] || die "manifest command field was executed"
assert_contains "$case_dir/log" "uv tool install safe==1.0.0"

# 15. Disabled records are documentation only.
new_case disabled
write_manifest '[{"name":"codex-lb","manager":"uv","package":"codex-lb","version":"0.0.0","runtime":"none","enable":false}]'
run_expect 0 --apply --manifest "$manifest" --state-dir "$state_dir" --prefix "$prefix"
assert_contains "$case_dir/stdout" "installed: 0"
assert_eq "$(wc -l <"$case_dir/log")" "0" "disabled record invoked a manager"
assert_eq "$(status_field '.result')" "ok" "disabled record status"

# 16. Unmanaged tools in the prefix are retained and never removed.
new_case retention
write_manifest "$uv_tool"
mkdir -p "$prefix/bin" "$prefix/lib/node_modules/unmanaged"
printf '#!/bin/sh\nexit 0\n' >"$prefix/bin/unmanaged"
chmod 755 "$prefix/bin/unmanaged"
printf '{"name":"unmanaged","version":"1.0.0"}\n' >"$prefix/lib/node_modules/unmanaged/package.json"
printf 'unmanaged\t1.0.0\n' >"$case_dir/fake/uv-tools.tsv"
run_expect 0 --apply --manifest "$manifest" --state-dir "$state_dir" --prefix "$prefix"
[ -x "$prefix/bin/unmanaged" ] || die "unmanaged command was removed"
[ -f "$prefix/lib/node_modules/unmanaged/package.json" ] || die "unmanaged npm package was removed"
assert_contains "$case_dir/fake/uv-tools.tsv" "unmanaged"
assert_not_contains "$case_dir/log" "uninstall"
assert_not_contains "$case_dir/log" "remove"

# 17. The production manifest is empty until O08 and is consumed unchanged.
new_case production-manifest
run_expect 0 --plan --manifest "$production_manifest" --state-dir "$state_dir" --prefix "$prefix"
assert_contains "$case_dir/stdout" "tools: 0"
assert_eq "$(status_field '.result')" "in-sync" "production plan status"
run_expect 0 --apply --manifest "$production_manifest" --state-dir "$state_dir" --prefix "$prefix"
assert_eq "$(status_field '.result')" "ok" "production apply status"
assert_eq "$(wc -l <"$case_dir/log")" "0" "production manifest invoked a manager"

echo "developer tools reconcile tests passed"
