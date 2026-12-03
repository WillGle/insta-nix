#!/usr/bin/env bash
# Functional tests for the runtime secrets guard and consumer credential check.
# All key material, ciphertext, and credential files are synthetic and are
# created in a temporary directory. No real secret is read or printed.
set -euo pipefail

secret_check="${SECRET_CHECK:?SECRET_CHECK is required}"
sops_guard="${SOPS_GUARD:?SOPS_GUARD is required}"
sops_install="${SOPS_INSTALL:?SOPS_INSTALL is required}"

readonly marker="INSTA_NIX_SYNTHETIC_MARKER_9c41f0d7"
readonly runtime_value="synthetic-runtime-credential"

fail() {
  printf 'secrets-runtime-test: %s\n' "$*" >&2
  exit 1
}

note() {
  printf 'ok: %s\n' "$*"
}

work="$(mktemp -d "${TMPDIR:-/tmp}/secrets-runtime.XXXXXX")"
cleanup() {
  rm -rf "$work"
}
trap cleanup EXIT

export HOME="$work/home"
export XDG_RUNTIME_DIR="$work/runtime"
mkdir -p "$HOME"
mkdir -p "$XDG_RUNTIME_DIR"
chmod 0700 "$XDG_RUNTIME_DIR"

mkdir -p \
  "$work/config" \
  "$work/consumer" \
  "$work/fixtures" \
  "$work/logs" \
  "$work/manifests" \
  "$work/offdevice" \
  "$work/status"

current_user="$(id -un)"
current_group="$(id -gn)"
current_uid="$(id -u)"
current_gid="$(id -g)"

# Choose an owner that cannot match the build user so metadata checks are
# deterministic even when tests run as root.
wrong_owner="root"
if [[ "$current_user" == "root" ]]; then
  wrong_owner="nobody"
fi

generate_key() {
  local path="$1"
  age-keygen -o "$path" 2>/dev/null
  chmod 0600 "$path"
  age-keygen -y "$path"
}

key_a="$work/offdevice/key-a.txt"
recipient_a="$(generate_key "$key_a")"
key_b="$work/offdevice/key-b.txt"
recipient_b="$(generate_key "$key_b")"

[[ -n "$recipient_a" && -n "$recipient_b" && "$recipient_a" != "$recipient_b" ]] ||
  fail 'synthetic age recipients were not generated'

[[ "$(dirname "$key_a")" != "$(dirname "$work/config")" ]] ||
  fail 'synthetic age key must not live beside encrypted configuration'

# Ciphertext fixtures are produced with the real sops binary. Plaintext
# fixtures are deleted immediately after encryption.
encrypt_fixture() {
  local plaintext="$1"
  local recipient="$2"
  local ciphertext="$3"

  sops encrypt \
    --age "$recipient" \
    --input-type yaml \
    --output-type yaml \
    "$plaintext" >"$ciphertext"
  rm -f "$plaintext"
  chmod 0644 "$ciphertext"

  if grep -Fq -- "$marker" "$ciphertext"; then
    fail "plaintext marker leaked into ciphertext: $ciphertext"
  fi
}

cat >"$work/fixtures/plain-secrets.yaml" <<EOF
restic: "$marker"
optional-api: "synthetic-optional-value"
EOF
encrypt_fixture "$work/fixtures/plain-secrets.yaml" "$recipient_a" "$work/config/secrets.yaml"

cat >"$work/fixtures/plain-rotation.yaml" <<EOF
restic: "$marker"
optional-api: "synthetic-rotated-value"
EOF
encrypt_fixture "$work/fixtures/plain-rotation.yaml" "$recipient_b" "$work/config/rotation.yaml"

cat >"$work/config/not-encrypted.yaml" <<EOF
restic: "synthetic-unencrypted-value"
EOF

# A sops-nix compatible manifest. userMode avoids root-only mounts and chown
# while exercising real decryption, file writing, and secret symlinks.
write_install_manifest() {
  local out="$1"
  local key_file="$2"
  local sops_file="$3"
  local secret_path="$4"

  jq -n \
    --arg name "restic" \
    --arg path "$secret_path" \
    --arg owner "$current_user" \
    --arg group "$current_group" \
    --argjson uid "$current_uid" \
    --argjson gid "$current_gid" \
    --arg sopsFile "$sops_file" \
    --arg ageKeyFile "$key_file" \
    --arg mount "$work/secrets.d" \
    --arg link "$work/secrets" \
    '{
      secrets: [{
        name: $name,
        key: $name,
        path: $path,
        owner: $owner,
        group: $group,
        uid: $uid,
        gid: $gid,
        sopsFile: $sopsFile,
        format: "yaml",
        mode: "0400",
        restartUnits: [],
        reloadUnits: []
      }],
      templates: [],
      secretsMountPoint: $mount,
      symlinkPath: $link,
      keepGenerations: 2,
      gnupgHome: "",
      sshKeyPaths: [],
      ageKeyFile: $ageKeyFile,
      ageSshKeyFile: "",
      ageSshKeyCmd: "",
      ageSshKeyPaths: [],
      useTmpfs: false,
      placeholderBySecretName: {},
      userMode: true,
      logging: { keyImport: false, secretChanges: false }
    }' >"$out"
}

write_install_manifest "$work/manifests/install-a.json" "$key_a" "$work/config/secrets.yaml" "$work/consumer/restic"
write_install_manifest "$work/manifests/install-b.json" "$key_b" "$work/config/rotation.yaml" "$work/consumer/restic-rotated"
write_install_manifest "$work/manifests/install-rotation-old-key.json" "$key_a" "$work/config/rotation.yaml" "$work/consumer/restic-rotated-wrong"
write_install_manifest "$work/manifests/install-missing-sops.json" "$key_a" "$work/config/missing.yaml" "$work/consumer/missing"
write_install_manifest "$work/manifests/install-unencrypted.json" "$key_a" "$work/config/not-encrypted.yaml" "$work/consumer/unencrypted"

# Guard helper. The guard must always exit zero so it cannot abort boot.
guard_status_path=""
run_guard() {
  local label="$1"
  local key_file="$2"
  local manifest="$3"
  local installer="${4:-$sops_install}"
  local status="$work/status/guard-$label.json"
  local log="$work/logs/guard-$label.log"
  local rc=0

  set +e
  "$sops_guard" \
    --key-file "$key_file" \
    --manifest "$manifest" \
    --status "$status" \
    --sops-install "$installer" >"$log" 2>&1
  rc=$?
  set -e

  [[ "$rc" -eq 0 ]] || fail "guard $label exited $rc instead of zero"
  [[ -f "$status" ]] || fail "guard $label did not write status"
  jq -e '(.schema == 1) and (.backend == "sops-nix") and (((.exitCode | type) == "number") or .exitCode == null)' \
    "$status" >/dev/null || fail "guard $label wrote malformed status"

  guard_status_path="$status"
}

expect_guard_result() {
  local label="$1"
  local expected="$2"
  local key_file="$3"
  local manifest="$4"
  local installer="${5:-$sops_install}"
  local actual

  run_guard "$label" "$key_file" "$manifest" "$installer"
  actual="$(jq -r '.result' "$guard_status_path")"
  [[ "$actual" == "$expected" ]] ||
    fail "guard $label: expected $expected, got $actual ($(jq -r '.reason // ""' "$guard_status_path"))"
  note "guard $label -> $expected"
}

expect_guard_result "missing-key" "blocked" "$work/offdevice/absent-key.txt" "$work/manifests/install-a.json"
jq -e '.reason == "age key file is missing"' "$guard_status_path" >/dev/null ||
  fail 'missing key status reason is not specific'

cp "$key_a" "$work/offdevice/key-a-world-readable.txt"
chmod 0644 "$work/offdevice/key-a-world-readable.txt"
expect_guard_result "world-readable-key" "blocked" "$work/offdevice/key-a-world-readable.txt" "$work/manifests/install-a.json"
jq -e '.reason | contains("permissions")' "$guard_status_path" >/dev/null ||
  fail 'wrong-permissions status reason is not specific'

: >"$work/offdevice/empty-key.txt"
chmod 0600 "$work/offdevice/empty-key.txt"
expect_guard_result "empty-key" "blocked" "$work/offdevice/empty-key.txt" "$work/manifests/install-a.json"

expect_guard_result "missing-manifest" "blocked" "$key_a" "$work/manifests/absent-manifest.json"

cp "$sops_install" "$work/offdevice/sops-not-executable"
chmod 0644 "$work/offdevice/sops-not-executable"
expect_guard_result "non-executable-installer" "blocked" "$key_a" "$work/manifests/install-a.json" "$work/offdevice/sops-not-executable"

printf 'not a manifest\n' >"$work/manifests/corrupt.json"
expect_guard_result "invalid-manifest" "failed" "$key_a" "$work/manifests/corrupt.json"

expect_guard_result "wrong-identity" "failed" "$key_a" "$work/manifests/install-rotation-old-key.json"

expect_guard_result "unencrypted-sops-file" "failed" "$key_a" "$work/manifests/install-unencrypted.json"

expect_guard_result "missing-sops-file" "failed" "$key_a" "$work/manifests/install-missing-sops.json"

expect_guard_result "ready" "ready" "$key_a" "$work/manifests/install-a.json"

[[ -L "$work/consumer/restic" || -f "$work/consumer/restic" ]] ||
  fail 'ready guard did not produce a consumer credential'
[[ "$(stat -Lc '%a' "$work/consumer/restic")" == "400" ]] ||
  fail 'consumer credential mode is not 0400'
if ! printf '%s' "$marker" | cmp -s - "$work/consumer/restic"; then
  fail 'decrypted runtime credential does not match the synthetic value'
fi
note 'runtime consumer received the decrypted credential'

# The typed consumer check must accept the real decrypted credential and
# reject missing, empty, wrongly-owned, and wrongly-moded files.
write_check_manifest() {
  local out="$1"
  local path="$2"
  local mode="$3"
  local owner="$4"
  local group="$5"
  local required="$6"

  jq -n \
    --arg path "$path" \
    --arg mode "$mode" \
    --arg owner "$owner" \
    --arg group "$group" \
    --argjson required "$required" \
    '{
      schema: 1,
      backend: "sops-nix",
      secrets: [{
        name: "restic",
        path: $path,
        mode: $mode,
        owner: $owner,
        group: $group,
        required: $required,
        purpose: "restic-password",
        application: "restic"
      }]
    }' >"$out"
}

check_rc=0
check_status_path=""
run_check() {
  local label="$1"
  local manifest="$2"
  shift 2
  local status="$work/status/check-$label.json"
  local log="$work/logs/check-$label.log"
  local rc=0

  set +e
  "$secret_check" --manifest "$manifest" --status "$status" "$@" >"$log" 2>&1
  rc=$?
  set -e

  check_rc="$rc"
  check_status_path="$status"
}

printf 'fixture-credential\n' >"$work/fixtures/restic-secret"
chmod 0400 "$work/fixtures/restic-secret"
printf 'fixture-credential\n' >"$work/fixtures/restic-world-readable"
chmod 0644 "$work/fixtures/restic-world-readable"
: >"$work/fixtures/restic-empty"
chmod 0400 "$work/fixtures/restic-empty"
mkdir -p "$work/fixtures/restic-directory"

write_check_manifest "$work/manifests/check-ok.json" "$work/consumer/restic" "0400" "$current_user" "$current_group" true
run_check "ok" "$work/manifests/check-ok.json" --json
[[ "$check_rc" -eq 0 ]] || fail "secret-check ok exited $check_rc"
jq -e '.result == "ok" and .secrets[0].state == "ok"' "$check_status_path" >/dev/null ||
  fail 'secret-check ok did not report a usable credential'
[[ "$(stat -c '%a' "$check_status_path")" == "644" ]] ||
  fail 'secret-check status file mode is not 0644'
note 'secret-check accepted the runtime credential'

write_check_manifest "$work/manifests/check-missing.json" "$work/fixtures/absent" "0400" "$current_user" "$current_group" true
run_check "missing" "$work/manifests/check-missing.json"
[[ "$check_rc" -eq 3 ]] || fail "secret-check missing exited $check_rc"
jq -e '.result == "missing" and .secrets[0].state == "missing"' "$check_status_path" >/dev/null ||
  fail 'secret-check missing did not report the missing state'
note 'missing required credential exits 3'

write_check_manifest "$work/manifests/check-optional.json" "$work/fixtures/absent" "0400" "$current_user" "$current_group" false
run_check "optional" "$work/manifests/check-optional.json"
[[ "$check_rc" -eq 0 ]] || fail "secret-check optional missing exited $check_rc"
jq -e '.result == "ok" and .secrets[0].state == "optional-missing"' "$check_status_path" >/dev/null ||
  fail 'optional missing credential was not reported as optional'
note 'missing optional credential does not block'

write_check_manifest "$work/manifests/check-mode.json" "$work/fixtures/restic-world-readable" "0400" "$current_user" "$current_group" true
run_check "mode" "$work/manifests/check-mode.json"
[[ "$check_rc" -eq 4 ]] || fail "secret-check wrong mode exited $check_rc"
jq -e '.result == "metadata" and .secrets[0].state == "metadata"' "$check_status_path" >/dev/null ||
  fail 'wrong credential mode was not reported as metadata'
note 'wrong credential mode exits 4'

write_check_manifest "$work/manifests/check-owner.json" "$work/fixtures/restic-secret" "0400" "$wrong_owner" "$current_group" true
run_check "owner" "$work/manifests/check-owner.json"
[[ "$check_rc" -eq 4 ]] || fail "secret-check wrong owner exited $check_rc"
jq -e '.result == "metadata"' "$check_status_path" >/dev/null ||
  fail 'wrong credential owner was not reported as metadata'
note 'wrong credential owner exits 4'

write_check_manifest "$work/manifests/check-empty.json" "$work/fixtures/restic-empty" "0400" "$current_user" "$current_group" true
run_check "empty" "$work/manifests/check-empty.json"
[[ "$check_rc" -eq 5 ]] || fail "secret-check empty exited $check_rc"
jq -e '.result == "empty" and .secrets[0].state == "empty"' "$check_status_path" >/dev/null ||
  fail 'empty credential was not reported'
note 'empty credential exits 5'

write_check_manifest "$work/manifests/check-directory.json" "$work/fixtures/restic-directory" "0400" "$current_user" "$current_group" true
run_check "directory" "$work/manifests/check-directory.json"
[[ "$check_rc" -eq 4 ]] || fail "secret-check non-regular file exited $check_rc"
jq -e '.result == "metadata" and .secrets[0].state == "not-regular"' "$check_status_path" >/dev/null ||
  fail 'non-regular credential was not reported'
note 'non-regular credential exits 4'

write_check_manifest "$work/manifests/check-filter.json" "$work/consumer/restic" "0400" "$current_user" "$current_group" true
run_check "unknown-filter" "$work/manifests/check-filter.json" --secret does-not-exist
[[ "$check_rc" -eq 2 ]] || fail "secret-check unknown filter exited $check_rc"
note 'unknown secret filter exits 2'

run_check "matching-filter" "$work/manifests/check-filter.json" --application restic
[[ "$check_rc" -eq 0 ]] || fail "secret-check matching filter exited $check_rc"
note 'matching application filter succeeds'

printf '{"schema":2}\n' >"$work/manifests/check-invalid.json"
run_check "invalid-manifest" "$work/manifests/check-invalid.json"
[[ "$check_rc" -eq 2 ]] || fail "secret-check invalid manifest exited $check_rc"
note 'invalid consumer manifest exits 2'

run_check "missing-manifest" "$work/manifests/absent.json"
[[ "$check_rc" -eq 2 ]] || fail "secret-check missing manifest exited $check_rc"
note 'missing consumer manifest exits 2'

# Rotation and recovery: an identity that cannot decrypt the rotated fixture
# must fail, the new identity must succeed, and an off-device backup of the new
# key must restore access after the working copy is removed.
expect_guard_result "rotation-old-key" "failed" "$key_a" "$work/manifests/install-rotation-old-key.json"
expect_guard_result "rotation-new-key" "ready" "$key_b" "$work/manifests/install-b.json"
if ! printf '%s' "$marker" | cmp -s - "$work/consumer/restic-rotated"; then
  fail 'rotated runtime credential does not match the synthetic value'
fi
note 'rotated ciphertext is readable only by the new identity'

backup_key="$work/offdevice/key-b.backup"
mv "$key_b" "$backup_key"
chmod 0600 "$backup_key"
expect_guard_result "recovery-without-key" "blocked" "$key_b" "$work/manifests/install-b.json"
cp "$backup_key" "$key_b"
chmod 0600 "$key_b"
expect_guard_result "recovery-from-backup" "ready" "$key_b" "$work/manifests/install-b.json"
note 'off-device key backup restores runtime provisioning'

# The synthetic marker must never appear in generated metadata, guard or
# consumer-check logs, status files, encrypted configuration, or the tools
# themselves. Decrypted consumer files are excluded because receiving that
# value is the intended runtime outcome.
scan_for_marker() {
  local target="$1"
  [[ -e "$target" ]] || return 0
  if grep -R -Fq -- "$marker" "$target"; then
    fail "synthetic marker leaked into $target"
  fi
}

scan_for_marker "$work/logs"
scan_for_marker "$work/status"
scan_for_marker "$work/manifests"
scan_for_marker "$work/config"
scan_for_marker "$secret_check"
scan_for_marker "$sops_guard"
scan_for_marker "$sops_install"
note 'synthetic marker absent from logs, status, manifests, ciphertext, and tools'

printf 'secrets-runtime tests passed\n'
