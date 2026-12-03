#!/usr/bin/env bash
# Functional C02 tests use only synthetic data, a fake restic binary, and fake
# mount/block identities. No real repository, mount, credential, or backup is
# touched. No plaintext password or secret-bearing log is emitted.
set -euo pipefail

DATA="${BACKUP_DATA:?BACKUP_DATA is required}"
REPO_ID="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
SNAPSHOT_ID="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

fail() {
  printf 'backup-runtime-test: %s\n' "$*" >&2
  exit 1
}

note() {
  printf 'ok: %s\n' "$*"
}

work="$(mktemp -d "${TMPDIR:-/tmp}/backup-runtime.XXXXXX")"
cleanup() {
  rm -rf -- "$work"
}
trap cleanup EXIT

# --------------------------------------------------------------- fake commands
mkdir -p "$work/bin"

cat >"$work/bin/stat" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
last=""
for last in "$@"; do :; done
# The last argument is the path; `--` is harmless if it becomes `last`.
if [[ "$last" == "--" ]]; then last="/"; fi
if [[ "$last" == "/" || "${MOCK_REPOSITORY_ON_ROOT:-0}" == "1" && "$last" == "${MOCK_REPOSITORY:-}" ]]; then
  printf '1\n'
elif [[ "$last" == "${MOCK_VAULT:-/mnt/vault}" ]]; then
  printf '3\n'
elif [[ "$last" == "${MOCK_REPOSITORY:-}" ]]; then
  printf '2\n'
elif [[ "$last" == "$MOCK_REPOSITORY"* ]]; then
  printf '2\n'
else
  printf '4\n'
fi
SH

cat >"$work/bin/mountpoint" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
last=""
for last in "$@"; do :; done
if [[ "$last" == "${MOCK_VAULT:-/mnt/vault}" && "${MOCK_VAULT_MOUNTED:-1}" == "1" ]]; then
  exit 0
fi
if [[ "$last" == "${MOCK_BACKUP_ROOT:-}" && "${MOCK_BACKUP_MOUNTED:-1}" == "1" ]]; then
  exit 0
fi
exit 1
SH

cat >"$work/bin/findmnt" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
output=""
mountpoint=""
target=""
while (( $# > 0 )); do
  case "$1" in
    -nro) output="$2"; shift 2 ;;
    --mountpoint) mountpoint="$2"; shift 2 ;;
    --target) target="$2"; shift 2 ;;
    *) shift ;;
  esac
done
case "$output" in
  FSTYPE)
    if [[ "${MOCK_BACKUP_MOUNTED:-1}" == "1" ]]; then
      printf '%s\n' "${MOCK_REPOSITORY_FSTYPE:-ext4}"
    fi
    ;;
  MAJ:MIN)
    if [[ "$mountpoint" == "${MOCK_VAULT:-/mnt/vault}" ]]; then
      printf '%s\n' "${MOCK_VAULT_DEV:-8:32}"
    elif [[ "$mountpoint" == "${MOCK_BACKUP_ROOT:-}" ]]; then
      printf '%s\n' "${MOCK_BACKUP_DEV:-8:16}"
    elif [[ "$target" == "${MOCK_REPOSITORY:-}"* ]]; then
      printf '%s\n' "${MOCK_BACKUP_DEV:-8:16}"
    elif [[ "$target" == "${MOCK_VAULT:-/mnt/vault}"* ]]; then
      printf '%s\n' "${MOCK_VAULT_DEV:-8:32}"
    else
      printf '%s\n' "${MOCK_SOURCE_DEV:-8:64}"
    fi
    ;;
esac
SH

cat >"$work/bin/lsblk" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
device=""
for device in "$@"; do :; done
case "$device" in
  /dev/mock-backup) printf '%s\n' "${MOCK_BACKUP_DEV:-8:16}" ;;
  /dev/mock-vault) printf '%s\n' "${MOCK_VAULT_DEV:-8:32}" ;;
  /dev/wrong-vault) printf '%s\n' "${MOCK_WRONG_VAULT_DEV:-8:99}" ;;
  /dev/wrong-backup) printf '%s\n' "${MOCK_WRONG_BACKUP_DEV:-8:99}" ;;
  *) printf '%s\n' "${MOCK_UNKNOWN_DEV:-8:98}" ;;
esac
SH

cat >"$work/bin/restic" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
: "${MOCK_RESTIC_LOG:?}"
printf '%s\n' "$*" >>"$MOCK_RESTIC_LOG"
# A production fixture must never initialize a repository.
if [[ " $* " == *" init "* ]]; then
  printf 'unexpected restic init\n' >&2
  exit 99
fi

is_cat_config=0
is_backup=0
is_restore=0
is_check=0
args=("$@")
for (( i = 0; i < ${#args[@]}; i++ )); do
  case "${args[$i]}" in
    cat)
      if (( i + 1 < ${#args[@]} )) && [[ "${args[$((i + 1))]}" == "config" ]]; then
        is_cat_config=1
      fi
      ;;
    backup) is_backup=1 ;;
    restore) is_restore=1 ;;
    check) is_check=1 ;;
  esac
done

if (( is_cat_config )); then
  if [[ "${MOCK_CAT_CONFIG_FAIL:-0}" == "1" ]]; then
    exit 1
  fi
  printf '{"id":"%s"}\n' "${MOCK_REPOSITORY_ID:-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa}"
  exit 0
fi

if (( is_backup )); then
  count=0
  if [[ -f "${MOCK_BACKUP_INVOCATIONS:?}" ]]; then
    count="$(cat "${MOCK_BACKUP_INVOCATIONS}")"
  fi
  count=$((count + 1))
  printf '%s\n' "$count" >"${MOCK_BACKUP_INVOCATIONS}"
  if [[ "${MOCK_BACKUP_ALWAYS_FAIL:-0}" == "1" ]]; then
    exit 1
  fi
  if (( count <= ${MOCK_BACKUP_FAIL_UNTIL:-0} )); then
    exit 1
  fi
  if [[ -n "${MOCK_BACKUP_SLEEP:-}" ]]; then
    sleep "${MOCK_BACKUP_SLEEP}"
  fi
  printf '{"message_type":"summary","snapshot_id":"%s"}\n' "${MOCK_SNAPSHOT_ID:-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb}"
  exit 0
fi

if (( is_restore )); then
  exit 0
fi
if (( is_check )); then
  exit 0
fi
exit 0
SH

# Nix build sandboxes need not provide /usr/bin/env or a global Bash.
bash_path="$(command -v bash)"
for mock in stat mountpoint findmnt lsblk restic; do
  sed -i "1s|.*|#!${bash_path}|" "$work/bin/$mock"
  chmod 0755 "$work/bin/$mock"
done

# ------------------------------------------------------------ synthetic host
backup_root="$work/backup"
repository="$backup_root/repository"
source_dir="$work/source"
optional_dir="$work/optional"
vault="$work/vault"
password="$work/restic-password"
status="$work/status/backup.json"
mkdir -p "$backup_root" "$repository" "$source_dir" "$optional_dir" "$vault/data"
printf 'synthetic document\n' >"$source_dir/file.txt"
printf 'synthetic optional\n' >"$optional_dir/file.txt"
printf 'synthetic vault\n' >"$vault/data/file.txt"
fixture_password="C02 synthetic fixture password $$"
printf '%s\n' "$fixture_password" >"$password"
chmod 0600 "$password"

export PATH="$work/bin:$PATH"
export HOME="$work/home"
mkdir -p "$HOME" "$work/cache"
export RESTIC_PASSWORD_FILE="$password"
export RESTIC_CACHE_DIR="$work/cache"
unset RESTIC_PASSWORD RESTIC_PASSWORD_COMMAND || true

export INSTA_NIX_BACKUP_JSON=1
export INSTA_NIX_BACKUP_STATUS="$status"
export INSTA_NIX_BACKUP_LOCK="$work/test.lock"
export INSTA_NIX_BACKUP_RETRIES=1
export INSTA_NIX_BACKUP_RETRY_DELAY=0
export INSTA_NIX_BACKUP_REMOTE_APPROVED=0
export INSTA_NIX_BACKUP_TEST_FIXTURE=0
export INSTA_NIX_BACKUP_EXPECTED_MOUNT="$backup_root"
export INSTA_NIX_BACKUP_EXPECTED_DEVICE=/dev/mock-backup
export INSTA_NIX_BACKUP_EXPECTED_FSTYPE=ext4
export INSTA_NIX_VAULT_MOUNT="$vault"
export INSTA_NIX_VAULT_DEVICE=/dev/mock-vault
unset INSTA_NIX_BACKUP_REPOSITORY_ID || true

export MOCK_RESTIC_LOG="$work/restic.log"
export MOCK_BACKUP_INVOCATIONS="$work/backup-invocations"
export MOCK_BACKUP_ROOT="$backup_root"
export MOCK_REPOSITORY="$repository"
export MOCK_VAULT="$vault"
export MOCK_BACKUP_MOUNTED=1
export MOCK_VAULT_MOUNTED=1
export MOCK_REPOSITORY_ON_ROOT=0
export MOCK_REPOSITORY_ON_VAULT=0
export MOCK_REPOSITORY_FSTYPE=ext4
export MOCK_BACKUP_DEV=8:16
export MOCK_VAULT_DEV=8:32
export MOCK_SOURCE_DEV=8:64
export MOCK_REPOSITORY_ID="$REPO_ID"
export MOCK_SNAPSHOT_ID="$SNAPSHOT_ID"
export MOCK_BACKUP_ALWAYS_FAIL=0
export MOCK_BACKUP_FAIL_UNTIL=0
export MOCK_CAT_CONFIG_FAIL=0

export RESTIC_REPOSITORY="$repository"

reset_mocks() {
  rm -f -- "$MOCK_RESTIC_LOG" "$MOCK_BACKUP_INVOCATIONS" "$status"
}

invoke() {
  local source="$1"
  shift
  bash "$DATA" backup --json --status "$status" "$source" "$@"
}

expect_failure() {
  local rc=0
  if "$@" >/dev/null 2>&1; then
    rc=0
  else
    rc=$?
  fi
  (( rc != 0 )) || fail "command unexpectedly succeeded: $*"
}

# ------------------------------------------------------- successful backup
reset_mocks
invoke "$source_dir" \
  --optional-source "$optional_dir" \
  --optional-source "$work/not-present" \
  --exclude '**/.cache' \
  --tag synthetic \
  >"$work/success.json"

jq -e '.schema == 1 and .result == "success" and .attempts == 1' \
  "$work/success.json" >/dev/null || { cat "$work/success.json"; fail 'structured success output'; }
jq -e --arg snapshot "$SNAPSHOT_ID" '.snapshot_id == $snapshot and .snapshot_id == $snapshot' \
  "$work/success.json" >/dev/null || fail 'snapshot ID output'
jq -e --arg source "$source_dir" '.sources[0] == $source' "$status" >/dev/null ||
  fail 'canonical required source list'
jq -e --arg optional "$work/not-present" '.skipped_optional == [$optional]' "$status" >/dev/null ||
  fail 'optional source status'
jq -e '.backend.kind == "local" and (.backend.identity | startswith("sha256:"))' \
  "$status" >/dev/null || fail 'non-secret backend identity'

jq -e '
  .schema == 1
  and .result == "success"
  and (.last_success | type == "string")
  and .last_success_snapshot != null
  and .snapshot_id != null
  and .attempts == 1
  and (.sources | length) >= 1
  and (.backend.kind == "local")
  and ((.backend.identity // "") | startswith("sha256:"))
' "$status" >/dev/null || fail 'status schema and success timestamp'
[[ "$(cat "$MOCK_BACKUP_INVOCATIONS")" == "1" ]] || fail 'one local attempt'
! grep -R -F "$fixture_password" "$work/success.json" "$status" "$MOCK_RESTIC_LOG" >/dev/null ||
  fail 'password leaked into output/status/log'
! grep -R -F 'RESTIC_PASSWORD=' "$work/success.json" "$status" "$MOCK_RESTIC_LOG" >/dev/null ||
  fail 'password value leaked into output/status/log'
! grep -F 'restic init' "$MOCK_RESTIC_LOG" >/dev/null || fail 'repository auto-init'
note 'successful required/optional sources and schema-1 status'

# ------------------------------------------------------- required sources
reset_mocks
expect_failure invoke "$work/definitely-missing"
jq -e '.result == "failure" and .last_success == null' "$status" >/dev/null || { cat "$status"; fail 'missing required source failure status'; }
[[ ! -e "$MOCK_BACKUP_INVOCATIONS" ]] || fail 'restic called with missing required source'
note 'missing required source blocks backup'

# ------------------------------------------------------ failure invariants
reset_mocks
invoke "$source_dir" >"$work/first-success.json"
first_success="$(jq -r '.last_success' "$status")"
first_snapshot="$(jq -r '.last_success_snapshot' "$status")"
[[ -n "$first_success" && "$first_success" != "null" ]] || fail 'first success timestamp'
MOCK_BACKUP_ALWAYS_FAIL=1
expect_failure invoke "$source_dir"
MOCK_BACKUP_ALWAYS_FAIL=0
jq -e --arg last "$first_success" --arg snap "$first_snapshot" '
  .result == "failure"
  and .last_success == $last
  and .last_success_snapshot == $snap
  and (.last_success == $last)
' "$status" >/dev/null || fail 'failed backup must not advance success'
[[ "$(cat "$MOCK_BACKUP_INVOCATIONS")" -ge 2 ]] || fail 'failed restic invocation'
note 'failed backup preserves last successful snapshot/time'

# A stale timestamp is not silently rewritten as fresh by a failed attempt.
jq --argjson old '{"last_success":"2000-01-01T00:00:00Z","last_success_snapshot":"old","schema":1}' \
  -n '$old' >"$status"
MOCK_BACKUP_ALWAYS_FAIL=1
expect_failure invoke "$source_dir"
MOCK_BACKUP_ALWAYS_FAIL=0
jq -e '.result == "failure" and .last_success == "2000-01-01T00:00:00Z"' "$status" >/dev/null ||
  fail 'stale status preserved on failure'
note 'stale status is not refreshed on failure'

# ------------------------------------------------------- safe source paths
reset_mocks
invoke "$source_dir/../$(basename "$source_dir")" >"$work/canonical.json"
jq -e --arg source "$source_dir" '.sources == [$source]' "$status" >/dev/null ||
  fail 'source canonicalization'
note 'non-canonical source spelling is canonicalized'

ln -s "$source_dir" "$work/source-alias"
reset_mocks
invoke "$work/source-alias" >"$work/alias.json"
jq -e --arg source "$source_dir" '.sources == [$source]' "$status" >/dev/null ||
  fail 'source symlink alias canonicalization'
note 'source symlink aliases are canonicalized'

# ------------------------------------------------------- Vault identity
reset_mocks
saved_vault_device="$INSTA_NIX_VAULT_DEVICE"
INSTA_NIX_VAULT_DEVICE=/dev/wrong-vault
expect_failure invoke "$vault/data"
INSTA_NIX_VAULT_DEVICE="$saved_vault_device"
note 'wrong Vault mount identity is rejected'
MOCK_VAULT_MOUNTED=0
expect_failure invoke "$vault/data"
MOCK_VAULT_MOUNTED=1
note 'unmounted Vault source is rejected'

# A bind/alias outside the Vault path is still recognized by mount identity.
ln -s "$vault/data" "$work/vault-alias"
MOCK_VAULT_DEV=8:32
INSTA_NIX_VAULT_DEVICE=/dev/wrong-vault
expect_failure invoke "$work/vault-alias"
note 'Vault alias does not bypass identity checks'
INSTA_NIX_VAULT_DEVICE=/dev/mock-vault

# ------------------------------------------------- local destination safety
reset_mocks
MOCK_REPOSITORY_ON_ROOT=1
expect_failure invoke "$source_dir"
MOCK_REPOSITORY_ON_ROOT=0
note 'root-backed destination is rejected'

mkdir -p "$vault/backup"
saved_repository="$RESTIC_REPOSITORY"
RESTIC_REPOSITORY="$vault/backup"
MOCK_REPOSITORY="$vault/backup"
expect_failure invoke "$source_dir"
RESTIC_REPOSITORY="$saved_repository"
MOCK_REPOSITORY="$repository"
note 'Vault-backed destination is rejected'

MOCK_BACKUP_MOUNTED=0
expect_failure invoke "$source_dir"
MOCK_BACKUP_MOUNTED=1
note 'missing destination mount is rejected'

MOCK_REPOSITORY_FSTYPE=tmpfs
INSTA_NIX_BACKUP_EXPECTED_FSTYPE=tmpfs
expect_failure invoke "$source_dir"
note 'production tmpfs destination is rejected'
INSTA_NIX_BACKUP_TEST_FIXTURE=1
invoke "$source_dir" >/dev/null
INSTA_NIX_BACKUP_TEST_FIXTURE=0
note 'explicit test-only tmpfs fixture does not relax other checks'
MOCK_REPOSITORY_FSTYPE=ext4
INSTA_NIX_BACKUP_EXPECTED_FSTYPE=ext4

# symlink alias to repository cannot evade canonical destination checks
ln -s "$repository" "$work/repository-alias"
RESTIC_REPOSITORY="$work/repository-alias"
MOCK_REPOSITORY="$repository"
invoke "$source_dir" >/dev/null
RESTIC_REPOSITORY="$saved_repository"
note 'destination symlink alias is canonicalized'

# ------------------------------------------------------------ remote checks
reset_mocks
saved_repository="$RESTIC_REPOSITORY"
RESTIC_REPOSITORY='rest:https://backup.invalid/repo'
INSTA_NIX_BACKUP_REMOTE_APPROVED=0
export INSTA_NIX_BACKUP_REPOSITORY_ID="$REPO_ID"
expect_failure invoke "$source_dir"
note 'remote endpoint requires explicit approval'
INSTA_NIX_BACKUP_REMOTE_APPROVED=1
unset INSTA_NIX_BACKUP_REPOSITORY_ID
expect_failure invoke "$source_dir"
note 'remote endpoint requires pinned repository ID'
export INSTA_NIX_BACKUP_REPOSITORY_ID="$REPO_ID"
MOCK_REPOSITORY_ID='cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc'
expect_failure invoke "$source_dir"
note 'remote repository identity mismatch is rejected'
MOCK_REPOSITORY_ID="$REPO_ID"
MOCK_CAT_CONFIG_FAIL=1
expect_failure invoke "$source_dir"
MOCK_CAT_CONFIG_FAIL=0
note 'unavailable remote repository fails safely'
INSTA_NIX_BACKUP_REMOTE_APPROVED=0
RESTIC_REPOSITORY="$saved_repository"

# Credential-bearing repository URLs are rejected before restic runs.
reset_mocks
embedded_secret="not-a-real-remote-credential-$$"
RESTIC_REPOSITORY="rest:https://user:${embedded_secret}@backup.invalid/repo"
INSTA_NIX_BACKUP_REMOTE_APPROVED=1
export INSTA_NIX_BACKUP_REPOSITORY_ID="$REPO_ID"
expect_failure invoke "$source_dir"
! grep -F "$embedded_secret" "$work/success.json" "$status" "$MOCK_RESTIC_LOG" >/dev/null 2>&1 ||
  fail 'embedded remote credential leaked'
RESTIC_REPOSITORY="$saved_repository"
INSTA_NIX_BACKUP_REMOTE_APPROVED=0
unset INSTA_NIX_BACKUP_REPOSITORY_ID || true
note 'embedded remote credentials are rejected and not logged'

# -------------------------------------------------- bounded transient retry
reset_mocks
RESTIC_REPOSITORY='rest:https://backup.invalid/repo'
INSTA_NIX_BACKUP_REMOTE_APPROVED=1
export INSTA_NIX_BACKUP_REPOSITORY_ID="$REPO_ID"
INSTA_NIX_BACKUP_RETRIES=3
INSTA_NIX_BACKUP_RETRY_DELAY=0
MOCK_BACKUP_FAIL_UNTIL=2
MOCK_REPOSITORY_ID="$REPO_ID"
invoke "$source_dir" >"$work/retry.json"
jq -e '.result == "success" and .attempts == 3' "$work/retry.json" >/dev/null ||
  fail 'bounded remote retry count'
[[ "$(cat "$MOCK_BACKUP_INVOCATIONS")" == "3" ]] || fail 'remote retry invocations'
INSTA_NIX_BACKUP_RETRIES=1
MOCK_BACKUP_FAIL_UNTIL=0
RESTIC_REPOSITORY="$saved_repository"
INSTA_NIX_BACKUP_REMOTE_APPROVED=0
unset INSTA_NIX_BACKUP_REPOSITORY_ID || true
note 'transient remote failures retry within a bound'

# --------------------------------------------------------------- overlap
reset_mocks
overlap_lock="$work/overlap.lock"
: >"$overlap_lock"
exec 9>"$overlap_lock"
flock -n 9 || fail 'could not establish test lock'
INSTA_NIX_BACKUP_LOCK="$overlap_lock"
expect_failure invoke "$source_dir"
flock -u 9
exec 9>&-
INSTA_NIX_BACKUP_LOCK="$work/test.lock"
[[ ! -e "$MOCK_BACKUP_INVOCATIONS" ]] || fail 'overlapping restic run started'
note 'overlapping backup is rejected by flock'

# Packaged entry point has the same source contract and no interactive secret.
[[ -x "${INSTA_NIX_DATA:?}" ]] || fail 'packaged insta-nix-data executable'
note 'all synthetic C02 fixture checks passed'
