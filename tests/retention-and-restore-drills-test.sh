#!/usr/bin/env bash
# C04 synthetic Restic repository only. No production repository, app data,
# credential, live restore, or real pruning. Only this temporary fixture may
# exercise actual `restic forget` + `restic prune`.
set -euo pipefail

DATA_SH="${DATA_SH:?DATA_SH is required}"
RESTORE_DRILL="${RESTORE_DRILL:?RESTORE_DRILL is required}"
fail() { printf 'c04-test: %s\n' "$*" >&2; exit 1; }
note() { printf 'ok: %s\n' "$*"; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/insta-c04.XXXXXX")"
if [[ -d /dev/shm && -w /dev/shm ]]; then
  REPO="$(mktemp -d /dev/shm/insta-c04-repo.XXXXXX)"
else
  REPO="$WORK/repository"
  mkdir "$REPO"
fi
cleanup() { rm -rf "$WORK"; if [[ "$REPO" == /dev/shm/insta-c04-repo.* ]]; then rm -rf "$REPO"; fi; }
trap cleanup EXIT


SOURCE="$WORK/source"
PASSWORD="$WORK/restic-password"
BACKUP_STATUS="$WORK/backup-status.json"
CHECK_STATUS="$WORK/check-status.json"
RESTORE_STATUS="$WORK/restore-drill-status.json"
LOCK="$WORK/backup.lock"
CACHE="$WORK/restic-cache"
mkdir -p "$SOURCE" "$CACHE"
printf '%s\n' 'synthetic restic fixture password' >"$PASSWORD"
chmod 0600 "$PASSWORD"

export RESTIC_REPOSITORY="$REPO"
export RESTIC_PASSWORD_FILE="$PASSWORD"
export RESTIC_CACHE_DIR="$CACHE"
unset RESTIC_PASSWORD RESTIC_PASSWORD_COMMAND || true
export INSTA_NIX_BACKUP_TEST_FIXTURE=1
export INSTA_NIX_BACKUP_LOCK="$LOCK"
export INSTA_NIX_BACKUP_JSON=1
export INSTA_NIX_BACKUP_STATUS="$BACKUP_STATUS"
export INSTA_NIX_BACKUP_CHECK_STATUS="$CHECK_STATUS"
export INSTA_NIX_RESTORE_DRILL_STATUS="$RESTORE_STATUS"
# Explicitly no production prune approval by default.
unset INSTA_NIX_BACKUP_PRUNE_APPROVED || true
unset INSTA_NIX_BACKUP_REPOSITORY_ID || true

restic --password-file "$PASSWORD" init --repo "$REPO" >/dev/null 2>&1
REPOSITORY_ID="$(restic --password-file "$PASSWORD" cat config --repo "$REPO" | jq -er '.id')"
[[ "$REPOSITORY_ID" =~ ^[a-f0-9]{64}$ ]] || fail 'synthetic repository ID'
export INSTA_NIX_BACKUP_REPOSITORY_ID="$REPOSITORY_ID"

# Three committed synthetic snapshots, same source/path, distinct content.
printf 'version-one\n' >"$SOURCE/known-fixture.txt"
bash "$DATA_SH" backup "$SOURCE" >/dev/null
SNAPSHOT1="$(restic --password-file "$PASSWORD" snapshots --json | jq -er 'sort_by(.time)[0].id')"
printf 'version-two\n' >"$SOURCE/known-fixture.txt"
cp "$SOURCE/known-fixture.txt" "$WORK/version-two.expected"
bash "$DATA_SH" backup "$SOURCE" >/dev/null
SNAPSHOT2="$(restic --password-file "$PASSWORD" snapshots --json | jq -er 'sort_by(.time)[1].id')"
printf 'version-three\n' >"$SOURCE/known-fixture.txt"
bash "$DATA_SH" backup "$SOURCE" >/dev/null
SNAPSHOT3="$(restic --password-file "$PASSWORD" snapshots --json | jq -er 'sort_by(.time)[2].id')"
[[ "$SNAPSHOT1" =~ ^[a-f0-9]{64}$ && "$SNAPSHOT2" =~ ^[a-f0-9]{64}$ && "$SNAPSHOT3" =~ ^[a-f0-9]{64}$ ]] ||
  fail 'multiple explicit snapshot IDs'
[[ "$SNAPSHOT1" != "$SNAPSHOT2" && "$SNAPSHOT2" != "$SNAPSHOT3" ]] || fail 'multiple snapshots'
note 'fixture Restic repository has multiple snapshots'

# Latest backup status is produced by C02; then independent C04 full check.
bash "$DATA_SH" check --json --status "$CHECK_STATUS" >"$WORK/check.json"
jq -e '.schema==1 and .result=="success" and .check_mode=="full-read-data" and .full==true and (.last_success|type=="string")' \
  "$CHECK_STATUS" >/dev/null || fail 'full check status'
jq -e --arg id "$REPOSITORY_ID" '.backend.repository_id==$id' "$CHECK_STATUS" >/dev/null ||
  fail 'check repository identity'
CHECK_LAST_SUCCESS="$(jq -er '.last_success' "$CHECK_STATUS")"
BACKUP_LAST_SUCCESS="$(jq -er '.last_success' "$BACKUP_STATUS")"
[[ -n "$CHECK_LAST_SUCCESS" && -n "$BACKUP_LAST_SUCCESS" ]] || fail 'independent status'
note 'weekly full integrity check status independent from backup status'

# The scheduled wrapper must reject sampled or incomplete checks and must not
# change permissions through a staging-root symlink.
jq '.full = false' "$CHECK_STATUS" >"$WORK/sampled.json"
jq 'del(.full)' "$CHECK_STATUS" >"$WORK/missing-full.json"
mkdir "$WORK/drill-target"
chmod 0755 "$WORK/drill-target"
ln -s "$WORK/drill-target" "$WORK/drill-link"
for check_file in "$WORK/sampled.json" "$WORK/missing-full.json"; do
  if INSTA_NIX_BACKUP_CHECK_STATUS="$check_file" INSTA_NIX_RESTORE_DRILL_STAGING_ROOT="$WORK/drill-target" bash "$RESTORE_DRILL" >/dev/null 2>&1; then
    fail 'incomplete integrity check authorized scheduled drill'
  fi
done
if INSTA_NIX_RESTORE_DRILL_STAGING_ROOT="$WORK/drill-link" bash "$RESTORE_DRILL" >/dev/null 2>&1; then
  fail 'symlink staging root accepted by scheduled drill'
fi
if INSTA_NIX_RESTORE_DRILL_STAGING_ROOT="$WORK/drill-link/" bash "$RESTORE_DRILL" >/dev/null 2>&1; then
  fail 'symlink staging root with trailing slash accepted by scheduled drill'
fi
if INSTA_NIX_RESTORE_DRILL_STAGING_ROOT=/ bash "$RESTORE_DRILL" >/dev/null 2>&1; then
  fail 'filesystem root accepted by scheduled drill'
fi
[[ "$(stat -c %a "$WORK/drill-target")" == 755 ]] || fail 'drill symlink target permissions changed'

# Retention dry-run is verified against actual restic 0.18.1 semantics.
BEFORE_PLAN="$(restic --password-file "$PASSWORD" snapshots --json | jq 'length')"
bash "$DATA_SH" retention-plan --json >"$WORK/retention-plan.json"
AFTER_PLAN="$(restic --password-file "$PASSWORD" snapshots --json | jq 'length')"
[[ "$BEFORE_PLAN" == "$AFTER_PLAN" && "$BEFORE_PLAN" == 3 ]] || fail 'retention dry-run mutated repository'
jq -e '.schema==1 and .result=="dry-run" and .dry_run==true and .prune==false and .retention.keep_last==1 and .retention.keep_daily==7 and .retention.keep_weekly==4 and .retention.keep_monthly==1 and (.plan|type=="array")' \
  "$WORK/retention-plan.json" >/dev/null || fail 'restic forget dry-run policy'
note 'restic forget --dry-run; tier B 7/4/1 + keep-last 1; no prune'

# Staged restore drill: explicit snapshot, new dir, restic verify + known bytes.
RESTORE="$WORK/staged-restore"
bash "$DATA_SH" restore-drill "$SNAPSHOT2" "$RESTORE" --json --status "$RESTORE_STATUS" >"$WORK/restore-drill.json"
[[ -f "$RESTORE$SOURCE/known-fixture.txt" ]] || fail 'staged restore output'
cmp -s "$RESTORE$SOURCE/known-fixture.txt" "$WORK/version-two.expected" || fail 'restored byte comparison'
cmp -s "$SOURCE/known-fixture.txt" <(printf 'version-three\n') || fail 'original source changed'
[[ "$(sha256sum "$SOURCE/known-fixture.txt" | cut -d' ' -f1)" == "$(printf 'version-three\n' | sha256sum | cut -d' ' -f1)" ]] ||
  fail 'original source changed'
jq -e '.schema==1 and .result=="success" and .full_restore==true and .verification=="restic restore --verify" and (.last_success|type=="string")' \
  "$RESTORE_STATUS" >/dev/null || fail 'restore drill status'
jq -e --arg id "$SNAPSHOT2" '.snapshot_id==$id and .last_success_snapshot==$id' "$RESTORE_STATUS" >/dev/null ||
  fail 'restore explicit snapshot ID'
[[ ! -e "$RESTORE/existing-sentinel" ]] || fail 'restore output not staged'
note 'explicit snapshot + NEW staging + restic restore --verify + byte comparison'

# Wrong snapshot/destination and existing target all fail closed.
if bash "$DATA_SH" restore-drill latest "$WORK/wrong-latest" >/dev/null 2>&1; then fail 'latest accepted'; fi
if bash "$DATA_SH" restore-drill 0000000000000000000000000000000000000000000000000000000000000000 "$WORK/wrong-snapshot" >/dev/null 2>&1; then
  fail 'wrong snapshot accepted'
fi
mkdir "$WORK/existing"
if bash "$DATA_SH" restore-drill "$SNAPSHOT2" "$WORK/existing" >/dev/null 2>&1; then fail 'existing target accepted'; fi
if bash "$DATA_SH" restore-drill "$SNAPSHOT2" "$REPO" >/dev/null 2>&1; then fail 'repository destination accepted'; fi
note 'wrong snapshot, latest, existing target, repository destination rejected'

# No prune on missing approval, latest failed check, or uncertain identity.
SNAPSHOTS_BEFORE_FAIL="$(restic --password-file "$PASSWORD" snapshots --json | jq 'length')"
if INSTA_NIX_BACKUP_PRUNE_APPROVED=0 bash "$DATA_SH" prune --approve-prune >/dev/null 2>&1; then
  fail 'prune without env approval'
fi
if bash "$DATA_SH" prune >/dev/null 2>&1; then fail 'prune without CLI approval'; fi
cp "$CHECK_STATUS" "$WORK/check-good.json"
jq '.result="failure"' "$CHECK_STATUS" >"$WORK/check-bad.json"
cp "$CHECK_STATUS" "$WORK/check-save.json"
cp "$WORK/check-bad.json" "$CHECK_STATUS"
if INSTA_NIX_BACKUP_PRUNE_APPROVED=1 bash "$DATA_SH" prune --approve-prune >/dev/null 2>&1; then
  fail 'prune with failed check'
fi
mv "$WORK/check-save.json" "$CHECK_STATUS"
if INSTA_NIX_BACKUP_REPOSITORY_ID=ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff \
  INSTA_NIX_BACKUP_PRUNE_APPROVED=1 bash "$DATA_SH" prune --approve-prune >/dev/null 2>&1; then
  fail 'prune with uncertain repository identity'
fi
SNAPSHOTS_AFTER_FAIL="$(restic --password-file "$PASSWORD" snapshots --json | jq 'length')"
[[ "$SNAPSHOTS_BEFORE_FAIL" == "$SNAPSHOTS_AFTER_FAIL" ]] || fail 'snapshot removed on unsafe prune'
note 'no prune without opt-in; no prune on failed check; no prune on uncertain identity'

# Latest backup failure also blocks pruning.
cp "$BACKUP_STATUS" "$WORK/backup-save.json"
jq '.result="failure"' "$BACKUP_STATUS" >"$WORK/backup-bad.json"
cp "$WORK/backup-bad.json" "$BACKUP_STATUS"
if INSTA_NIX_BACKUP_PRUNE_APPROVED=1 bash "$DATA_SH" prune --approve-prune >/dev/null 2>&1; then
  fail 'prune with failed backup'
fi
mv "$WORK/backup-save.json" "$BACKUP_STATUS"
[[ "$(restic --password-file "$PASSWORD" snapshots --json | jq 'length')" == "$SNAPSHOTS_BEFORE_FAIL" ]] ||
  fail 'snapshot removed after failed backup status'
note 'never prune if latest backup failed'

# Only explicitly approved TEMPORARY fixture pruning is exercised. We leave
# at least one verified recovery snapshot and recheck identity/integrity.
FIXTURE_BEFORE="$(restic --password-file "$PASSWORD" snapshots --json | jq 'length')"
[[ "$FIXTURE_BEFORE" -ge 1 ]] || fail 'fixture retention precondition'
# Re-run full check to make status fresh after negative tests did not mutate.
bash "$DATA_SH" check --json --status "$CHECK_STATUS" >/dev/null
INSTA_NIX_BACKUP_PRUNE_APPROVED=1 bash "$DATA_SH" prune --approve-prune --json >"$WORK/prune.json"
FIXTURE_AFTER="$(restic --password-file "$PASSWORD" snapshots --json | jq 'length')"
[[ "$FIXTURE_AFTER" -ge 1 ]] || fail 'no verified recovery snapshot preserved'
restic --password-file "$PASSWORD" check --read-data >/dev/null 2>&1 || fail 'post-prune repository integrity'
jq -e '.result=="success" and .explicit_opt_in==true and .dry_run_first==true and .post_prune_check==true' \
  "$WORK/prune.json" >/dev/null || fail 'fixture prune result'
# Preserve explicit recovery snapshot after retention.
restic --password-file "$PASSWORD" snapshots --json "$SNAPSHOT3" >/dev/null 2>&1 ||
  fail 'latest verified recovery snapshot removed'
note 'fixture-only explicit prune + keep-last 1 + post-prune integrity + retained snapshot'

# Missing data/corrupt data failure is visible and cannot authorize pruning.
PACK="$(find "$REPO/data" -type f -name '*' -print -quit)"
if [[ -n "$PACK" ]]; then
  chmod u+w "$PACK" || true
  printf 'x' >>"$PACK"
  if bash "$DATA_SH" check --json --status "$CHECK_STATUS" >/dev/null 2>&1; then
    fail 'corrupt repository check succeeded'
  fi
  jq -e '.result=="failure" and (.last_success|type=="string")' "$CHECK_STATUS" >/dev/null ||
    fail 'corrupt check status and preserved last success'
  if INSTA_NIX_BACKUP_PRUNE_APPROVED=1 bash "$DATA_SH" prune --approve-prune >/dev/null 2>&1; then
    fail 'prune with corrupt latest check'
  fi
  # Do not restore test pack in a synthetic repo; no production data.
fi
note 'missing/corrupt repository check failure blocks pruning'
printf 'C04 synthetic retention/integrity/restore checks passed\n'
