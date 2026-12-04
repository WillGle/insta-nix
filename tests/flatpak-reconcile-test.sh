#!/usr/bin/env bash
set -euo pipefail

reconciler="${RECONCILER:?RECONCILER is required}"
fake_flatpak="${FAKE_FLATPAK:?FAKE_FLATPAK is required}"
production_manifest="${PRODUCTION_MANIFEST:?PRODUCTION_MANIFEST is required}"

# The reconciler never talks to a real installation during tests.
export FLATPAK_BIN="$fake_flatpak"

work_root="$(mktemp -d)"
trap 'rm -rf "$work_root"' EXIT

case_name=""
case_dir=""
manifest=""
state_dir=""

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
  mkdir -p "$case_dir/fake"
  : >"$case_dir/log"
  export FAKE_FLATPAK_STATE="$case_dir/fake"
  export FAKE_FLATPAK_LOG="$case_dir/log"
  manifest="$case_dir/manifest.json"
  state_dir="$case_dir/reconcile"
}

write_manifest() {
  local apps="$1"
  jq -n --argjson apps "$apps" '{
    schema: 1,
    remotes: {
      flathub: { url: "https://dl.flathub.org/repo/flathub.flatpakrepo" }
    },
    apps: $apps
  }' >"$manifest"
}

run_expect() {
  local expected="$1"
  shift
  local rc=0
  set +e
  "$reconciler" "$@" >"$case_dir/stdout" 2>"$case_dir/stderr"
  rc=$?
  set -e
  if [ "$rc" -ne "$expected" ]; then
    echo "FAIL: expected exit $expected, got $rc for: $*" >&2
    cat "$case_dir/stdout" >&2 || true
    cat "$case_dir/stderr" >&2 || true
    exit 1
  fi
}

status_field() {
  jq -r "$1" "$state_dir/status.json"
}

# 1. Plan on an empty installation reports approved refs, but never mutates.
new_case plan-empty
write_manifest '[
  {"id":"com.brave.Browser","scope":"user","remote":"flathub","branch":"stable","kind":"app","enable":true,"commit":null,"version":null},
  {"id":"org.kicad.KiCad.Library.Symbols","scope":"user","remote":"flathub","branch":"stable","kind":"runtime","enable":false,"commit":null,"version":null}
]'
run_expect 0 --plan --read-only --user --manifest "$manifest" --state-dir "$case_dir/readonly-state"
[ ! -e "$case_dir/readonly-state" ] || die "read-only plan created state"
run_expect 2 --apply --read-only --user --manifest "$manifest" --state-dir "$case_dir/readonly-state"
run_expect 0 --plan --user --manifest "$manifest" --state-dir "$state_dir"
assert_contains "$case_dir/stdout" "remote-missing: flathub"
assert_contains "$case_dir/stdout" "missing: app:com.brave.Browser:stable"
assert_not_contains "$case_dir/stdout" "org.kicad"
assert_count "$case_dir/log" "remote-add" 0
assert_count "$case_dir/log" " install " 0
assert_eq "$(status_field '.result')" "planned" "plan status result"
assert_eq "$(status_field '.missing | length')" "1" "plan missing count"
assert_eq "$(status_field '.missing_remotes[0]')" "flathub" "plan missing remote"

# 2. Empty install adds only missing approved refs; a second run is a no-op.
new_case apply-empty
write_manifest '[
  {"id":"com.brave.Browser","scope":"user","remote":"flathub","branch":"stable","kind":"app","enable":true,"commit":null,"version":null}
]'
run_expect 0 --apply --user --manifest "$manifest" --state-dir "$state_dir"
assert_contains "$case_dir/log" "remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo"
assert_contains "$case_dir/log" "install --app --noninteractive --assumeyes flathub com.brave.Browser//stable"
assert_contains "$FAKE_FLATPAK_STATE/installed.tsv" "com.brave.Browser/x86_64/stable"
assert_eq "$(status_field '.result')" "ok" "apply status result"
assert_eq "$(status_field '.missing | length')" "0" "apply missing count"
first_installs="$(grep -Fc -- " install " "$case_dir/log" || true)"
first_remote_adds="$(grep -Fc -- "remote-add" "$case_dir/log" || true)"
run_expect 0 --apply --user --manifest "$manifest" --state-dir "$state_dir"
assert_count "$case_dir/log" " install " "$first_installs"
assert_count "$case_dir/log" "remote-add" "$first_remote_adds"
assert_eq "$(status_field '.result')" "ok" "second apply status result"

# 3. Existing unrelated apps are retained; no deletion or update path is used.
new_case retention
write_manifest '[
  {"id":"com.brave.Browser","scope":"user","remote":"flathub","branch":"stable","kind":"app","enable":true,"commit":null,"version":null}
]'
printf 'user\tapp\torg.example.Unknown/x86_64/stable\tflathub\n' \
  >"$FAKE_FLATPAK_STATE/installed.tsv"
run_expect 0 --apply --user --manifest "$manifest" --state-dir "$state_dir"
assert_contains "$FAKE_FLATPAK_STATE/installed.tsv" "org.example.Unknown"
assert_count "$case_dir/log" "uninstall" 0
assert_count "$case_dir/log" "--delete-data" 0
assert_count "$case_dir/log" "--unused" 0
assert_count "$case_dir/log" " update " 0

# 4. A remote with an unexpected URL blocks both plan and apply.
new_case wrong-remote
write_manifest '[
  {"id":"com.brave.Browser","scope":"user","remote":"flathub","branch":"stable","kind":"app","enable":true,"commit":null,"version":null}
]'
printf 'user\tflathub\thttps://evil.example/repo/\n' >"$FAKE_FLATPAK_STATE/remotes.tsv"
run_expect 3 --plan --user --manifest "$manifest" --state-dir "$state_dir"
assert_contains "$case_dir/stderr" "unexpected URL"
assert_count "$case_dir/log" " install " 0
assert_count "$case_dir/log" "remote-add" 0
assert_eq "$(status_field '.result')" "blocked" "plan blocked result"
assert_eq "$(status_field '.exit_code')" "3" "plan blocked exit code"
run_expect 3 --apply --user --manifest "$manifest" --state-dir "$state_dir"
assert_count "$case_dir/log" " install " 0
assert_count "$case_dir/log" "remote-add" 0

# 5. User and system scopes are reconciled independently.
new_case separation
write_manifest '[
  {"id":"com.brave.Browser","scope":"user","remote":"flathub","branch":"stable","kind":"app","enable":true,"commit":null,"version":null},
  {"id":"com.discordapp.Discord","scope":"user","remote":"flathub","branch":"stable","kind":"app","enable":true,"commit":null,"version":null},
  {"id":"org.signal.Signal","scope":"system","remote":"flathub","branch":"stable","kind":"app","enable":true,"commit":null,"version":null}
]'
run_expect 0 --apply --user --manifest "$manifest" --state-dir "$case_dir/user-state"
cp "$case_dir/log" "$case_dir/user.log"
: >"$case_dir/log"
run_expect 0 --apply --system --manifest "$manifest" --state-dir "$case_dir/system-state"
cp "$case_dir/log" "$case_dir/system.log"
assert_contains "$case_dir/user.log" "user install --app --noninteractive --assumeyes flathub com.brave.Browser//stable"
assert_contains "$case_dir/user.log" "user install --app --noninteractive --assumeyes flathub com.discordapp.Discord//stable"
assert_not_contains "$case_dir/user.log" "org.signal.Signal"
assert_contains "$case_dir/system.log" "system install --app --noninteractive --assumeyes flathub org.signal.Signal//stable"
assert_not_contains "$case_dir/system.log" "com.brave.Browser"
if grep -Fq $'system\tapp\tcom.brave.Browser' "$FAKE_FLATPAK_STATE/installed.tsv"; then
  die "user app was installed into system scope"
fi
if grep -Fq $'user\tapp\torg.signal.Signal' "$FAKE_FLATPAK_STATE/installed.tsv"; then
  die "system app was installed into user scope"
fi

# 6. Install network failure is retried a bounded number of times and recorded.
new_case install-failure
write_manifest '[
  {"id":"com.brave.Browser","scope":"user","remote":"flathub","branch":"stable","kind":"app","enable":true,"commit":null,"version":null}
]'
touch "$FAKE_FLATPAK_STATE/fail-install"
run_expect 5 --apply --user --manifest "$manifest" --state-dir "$state_dir" \
  --max-attempts 2 --backoff-seconds 0
assert_count "$case_dir/log" " install " 2
assert_eq "$(status_field '.result')" "failed" "install failure result"
assert_eq "$(status_field '.errors | length')" "1" "install failure error count"
assert_no_secret "SECRET-INSTALL-MARKER"

# 7. Remote-add network failure is also bounded and recorded.
new_case remote-failure
write_manifest '[
  {"id":"com.brave.Browser","scope":"user","remote":"flathub","branch":"stable","kind":"app","enable":true,"commit":null,"version":null}
]'
touch "$FAKE_FLATPAK_STATE/fail-remote-add"
run_expect 5 --apply --user --manifest "$manifest" --state-dir "$state_dir" \
  --max-attempts 2 --backoff-seconds 0
assert_count "$case_dir/log" "remote-add" 2
assert_count "$case_dir/log" " install " 0
assert_eq "$(status_field '.result')" "failed" "remote failure result"
assert_no_secret "SECRET-REMOTE-ADD-MARKER"

# 8. A disabled optional extension is not requested or installed.
new_case optional-extension
write_manifest '[
  {"id":"com.brave.Browser","scope":"user","remote":"flathub","branch":"stable","kind":"app","enable":true,"commit":null,"version":null},
  {"id":"org.kicad.KiCad.Library.Footprints","scope":"user","remote":"flathub","branch":"stable","kind":"runtime","enable":false,"commit":null,"version":null}
]'
run_expect 0 --apply --user --manifest "$manifest" --state-dir "$state_dir"
assert_count "$case_dir/log" "org.kicad" 0
assert_eq "$(status_field '.missing | length')" "0" "optional extension missing count"
assert_eq "$(status_field '.installed | length')" "1" "optional extension installed count"

# 9. --status is read-only and reports never-run before the first run.
new_case status-command
write_manifest '[
  {"id":"com.brave.Browser","scope":"user","remote":"flathub","branch":"stable","kind":"app","enable":true,"commit":null,"version":null}
]'
run_expect 0 --status --user --manifest "$manifest" --state-dir "$state_dir"
assert_eq "$(jq -r '.result' "$case_dir/stdout")" "never-run" "initial status result"
assert_eq "$(wc -l <"$case_dir/log")" "0" "status must not invoke flatpak"
run_expect 0 --apply --user --manifest "$manifest" --state-dir "$state_dir"
log_before="$(wc -l <"$case_dir/log")"
run_expect 0 --status --user --manifest "$manifest" --state-dir "$state_dir"
log_after="$(wc -l <"$case_dir/log")"
assert_eq "$log_after" "$log_before" "status must not invoke flatpak after apply"
assert_eq "$(jq -r '.result' "$case_dir/stdout")" "ok" "status result after apply"

# 10. The Nix-generated production manifest is consumed without changes.
new_case production-manifest
run_expect 0 --plan --user --manifest "$production_manifest" --state-dir "$case_dir/user-state"
assert_eq "$(jq -r '.missing | length' "$case_dir/user-state/status.json")" "11" "production user refs"
assert_contains "$case_dir/stdout" "missing: app:com.brave.Browser:stable"
assert_not_contains "$case_dir/stdout" "org.kicad.KiCad.Library"
run_expect 0 --plan --system --manifest "$production_manifest" --state-dir "$case_dir/system-state"
assert_eq "$(jq -r '.missing | length' "$case_dir/system-state/status.json")" "1" "production system refs"
assert_contains "$case_dir/stdout" "missing: app:org.signal.Signal:stable"

# 11. Concurrent runs are locked out with a clear exit status.
new_case lock
write_manifest '[
  {"id":"com.brave.Browser","scope":"user","remote":"flathub","branch":"stable","kind":"app","enable":true,"commit":null,"version":null}
]'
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
run_expect 6 --apply --user --manifest "$manifest" --state-dir "$state_dir"
wait "$holder"
run_expect 0 --apply --user --manifest "$manifest" --state-dir "$state_dir"

# 12. Scope/mode arguments are explicit and mutually exclusive.
new_case usage
write_manifest '[
  {"id":"com.brave.Browser","scope":"user","remote":"flathub","branch":"stable","kind":"app","enable":true,"commit":null,"version":null}
]'
run_expect 2 --plan --manifest "$manifest" --state-dir "$state_dir"
run_expect 2 --user --manifest "$manifest" --state-dir "$state_dir"
run_expect 2 --plan --user --system --manifest "$manifest" --state-dir "$state_dir"

# 13. An invalid manifest fails closed.
new_case invalid-manifest
printf '{}\n' >"$manifest"
run_expect 1 --plan --user --manifest "$manifest" --state-dir "$state_dir"
assert_eq "$(status_field '.result')" "failed" "invalid manifest result"
assert_no_secret "SECRET"

echo "flatpak reconcile tests passed"
