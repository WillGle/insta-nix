#!/usr/bin/env bash
# C03 synthetic tests only. No real application, service, database, or backup
# repository is read or modified. No output contains application payload data.
set -euo pipefail

APP_SNAPSHOT="${APP_SNAPSHOT:?APP_SNAPSHOT is required}"
SQLITE="${SQLITE:?SQLITE is required}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/app-snapshots.XXXXXX")"
cleanup() { rm -rf -- "$WORK"; }
trap cleanup EXIT

fail() { printf 'application-snapshots-test: %s\n' "$*" >&2; exit 1; }
note() { printf 'ok: %s\n' "$*"; }

mkdir -p "$WORK/bin" "$WORK/stage" "$WORK/home"
chmod 0700 "$WORK/stage"
printf '#!/usr/bin/env bash\n' >"$WORK/bin/bash-placeholder"
# Real Bash is required inside generated fixture scripts.
BASH_BIN="$(command -v bash)"
printf '#!%s\nexit 0\n' "$BASH_BIN" >"$WORK/bin/noop"
chmod 0755 "$WORK/bin/noop"

make_apps() {
  local file="$1" apps="$2"
  printf '%s\n' "$apps" >"$file"
}

# A symlink staging root must be rejected before changing its target.
printf '%s\n' '{"schema":1,"applications":[]}' >"$WORK/empty-apps.json"
mkdir "$WORK/symlink-target"
chmod 0755 "$WORK/symlink-target"
ln -s "$WORK/symlink-target" "$WORK/stage-link"
if "$APP_SNAPSHOT" prepare --applications "$WORK/empty-apps.json" --staging-root "$WORK/stage-link" >/dev/null 2>&1; then
  fail 'symlink staging root accepted'
fi
if "$APP_SNAPSHOT" prepare --applications "$WORK/empty-apps.json" --staging-root "$WORK/stage-link/" >/dev/null 2>&1; then
  fail 'symlink staging root with trailing slash accepted'
fi
[[ "$(stat -c %a "$WORK/symlink-target")" == 755 ]] || fail 'symlink target permissions changed'
mkdir "$WORK/stage/run.keep"
ln -s "$WORK/stage/run.keep" "$WORK/stage/run.link"
if "$APP_SNAPSHOT" cleanup "$WORK/stage" "$WORK/stage/run.link/" >/dev/null 2>&1; then
  fail 'symlink cleanup stage with trailing slash accepted'
fi
[[ -d "$WORK/stage/run.keep" ]] || fail 'symlink cleanup removed its target'

# ------------------------------- synthetic SQLite WAL + original-unchanged
DB="$WORK/wal.db"
"$SQLITE" -batch "$DB" <<'SQL'
PRAGMA journal_mode=WAL;
PRAGMA wal_autocheckpoint=0;
CREATE TABLE known_fixture(id INTEGER PRIMARY KEY, value TEXT NOT NULL);
INSERT INTO known_fixture(id,value) VALUES(1,'committed-synthetic-record');
CREATE TABLE uncommitted(id INTEGER PRIMARY KEY);
SQL

mkfifo "$WORK/wal.fifo"
"$SQLITE" -batch "$DB" <"$WORK/wal.fifo" >"$WORK/writer.out" 2>"$WORK/writer.err" &
WRITER=$!
exec 3>"$WORK/wal.fifo"
printf 'BEGIN IMMEDIATE;\nINSERT INTO uncommitted(id) VALUES(99);\n' >&3
sleep 0.2
[[ -e "$DB-wal" ]] || fail 'synthetic WAL was not created'
cp -- "$DB" "$WORK/db.before"
cp -- "$DB-wal" "$WORK/wal.before"

APPS="$WORK/apps-wal.json"
make_apps "$APPS" "{\"schema\":1,\"applications\":[{\"name\":\"wal\",\"kind\":\"sqlite\",\"consistency\":\"sqlite-online\",\"enabled\":true,\"required\":true,\"database\":\"$DB\"}]}"
STAGE="$("$APP_SNAPSHOT" prepare --applications "$APPS" --staging-root "$WORK/stage")"
SNAP="$STAGE/applications/wal/database.sqlite"
[[ -f "$SNAP" ]] || fail 'SQLite online snapshot missing'
[[ "$("$SQLITE" -readonly -batch -noheader "$SNAP" 'PRAGMA integrity_check;')" == ok ]] ||
  fail 'snapshot integrity check'
[[ "$("$SQLITE" -readonly -batch -noheader "$SNAP" "SELECT value FROM known_fixture WHERE id=1;")" == committed-synthetic-record ]] ||
  fail 'known synthetic record missing after snapshot'
[[ "$("$SQLITE" -readonly -batch -noheader "$SNAP" 'SELECT count(*) FROM uncommitted;')" == 0 ]] ||
  fail 'uncommitted WAL transaction leaked into snapshot'
cmp -s -- "$DB" "$WORK/db.before" || fail 'original database changed'
cmp -s -- "$DB-wal" "$WORK/wal.before" || fail 'original WAL changed'

mkdir "$WORK/restored"
cp -- "$SNAP" "$WORK/restored/database.sqlite"
[[ "$("$SQLITE" -readonly -batch -noheader "$WORK/restored/database.sqlite" 'PRAGMA integrity_check;')" == ok ]] ||
  fail 'restored snapshot integrity'
[[ "$("$SQLITE" -readonly -batch -noheader "$WORK/restored/database.sqlite" "SELECT value FROM known_fixture WHERE id=1;")" == committed-synthetic-record ]] ||
  fail 'restored known synthetic record'
note 'synthetic SQLite WAL transaction, snapshot, restore, integrity, and original-unchanged'

printf 'ROLLBACK;\n' >&3
exec 3>&-
wait "$WRITER" || true

# ------------------------------- required vs optional unavailable applications
OPT="$WORK/apps-optional.json"
make_apps "$OPT" "{\"schema\":1,\"applications\":[{\"name\":\"optional-sqlite\",\"kind\":\"sqlite\",\"consistency\":\"sqlite-online\",\"enabled\":true,\"required\":false,\"database\":\"$WORK/does-not-exist.db\"}]}"
OPT_STAGE="$("$APP_SNAPSHOT" prepare --applications "$OPT" --staging-root "$WORK/stage")"
jq -e '.applications[0].name == "optional-sqlite" and .applications[0].status == "omitted-unavailable" and .applications[0].required == false and .applications[0].output == null' \
  "$OPT_STAGE/snapshot-manifest.json" >/dev/null || fail 'optional unavailable status'
note 'optional unavailable app omitted with explicit status'

REQ="$WORK/apps-required.json"
make_apps "$REQ" "{\"schema\":1,\"applications\":[{\"name\":\"required-sqlite\",\"kind\":\"sqlite\",\"consistency\":\"sqlite-online\",\"enabled\":true,\"required\":true,\"database\":\"$WORK/does-not-exist.db\"}]}"
if "$APP_SNAPSHOT" prepare --applications "$REQ" --staging-root "$WORK/stage" >/dev/null 2>&1; then
  fail 'missing required app source succeeded'
fi
note 'missing required app source fails closed'

# ----------------------------------------------- successful/failed custom hook
HOOK_OK="$WORK/bin/hook-ok"
cat >"$HOOK_OK" <<SH
#!$BASH_BIN
set -euo pipefail
printf 'synthetic staged payload\n' >"\$PWD/hook-output.txt"
SH
chmod 0755 "$HOOK_OK"

CUSTOM_OK="$WORK/apps-custom-ok.json"
make_apps "$CUSTOM_OK" "{\"schema\":1,\"applications\":[{\"name\":\"custom-ok\",\"kind\":\"custom\",\"consistency\":\"app-native\",\"enabled\":true,\"required\":true,\"command\":\"$HOOK_OK\",\"args\":[],\"output\":\"hook-output.txt\"}]}"
CUSTOM_STAGE="$("$APP_SNAPSHOT" prepare --applications "$CUSTOM_OK" --staging-root "$WORK/stage")"
[[ -f "$CUSTOM_STAGE/applications/custom-ok/hook-output.txt" ]] || fail 'custom hook output missing'
jq -e '.applications[0].status == "exported" and .applications[0].consistency == "app-native"' \
  "$CUSTOM_STAGE/snapshot-manifest.json" >/dev/null || fail 'custom hook status'
note 'successful custom hook produces restricted staged output'

HOOK_FAIL="$WORK/bin/hook-fail"
printf '#!%s\nexit 42\n' "$BASH_BIN" >"$HOOK_FAIL"
chmod 0755 "$HOOK_FAIL"
CUSTOM_FAIL="$WORK/apps-custom-fail.json"
make_apps "$CUSTOM_FAIL" "{\"schema\":1,\"applications\":[{\"name\":\"custom-fail\",\"kind\":\"custom\",\"consistency\":\"app-native\",\"enabled\":true,\"required\":true,\"command\":\"$HOOK_FAIL\",\"args\":[]}]}"
if "$APP_SNAPSHOT" prepare --applications "$CUSTOM_FAIL" --staging-root "$WORK/stage" >/dev/null 2>&1; then
  fail 'failed required hook succeeded'
fi
note 'failed required custom hook blocks snapshot success'

CUSTOM_FAIL_OPTIONAL="$WORK/apps-custom-fail-optional.json"
make_apps "$CUSTOM_FAIL_OPTIONAL" "{\"schema\":1,\"applications\":[{\"name\":\"custom-fail\",\"kind\":\"custom\",\"consistency\":\"app-native\",\"enabled\":true,\"required\":false,\"command\":\"$HOOK_FAIL\",\"args\":[]}]}"
OPT_FAIL_STAGE="$("$APP_SNAPSHOT" prepare --applications "$CUSTOM_FAIL_OPTIONAL" --staging-root "$WORK/stage")"
jq -e '.applications[0].status == "omitted-export-failed" and .applications[0].required == false' \
  "$OPT_FAIL_STAGE/snapshot-manifest.json" >/dev/null || fail 'optional failed hook status'
note 'optional failed hook omitted with explicit status'

# ------------------------------------------------------- unavailable application
SCREEN_FAIL="$WORK/apps-screen-unavailable.json"
make_apps "$SCREEN_FAIL" "{\"schema\":1,\"applications\":[{\"name\":\"screen-time\",\"kind\":\"screen-time\",\"consistency\":\"sqlite-native\",\"enabled\":true,\"required\":true,\"command\":\"$WORK/no-such-screen-time\",\"database\":\"$DB\",\"home\":\"$WORK/home\",\"stateDirectory\":\"$WORK/home/.local/state/screen-time\"}]}"
if "$APP_SNAPSHOT" prepare --applications "$SCREEN_FAIL" --staging-root "$WORK/stage" >/dev/null 2>&1; then
  fail 'unavailable required app succeeded'
fi
note 'unavailable required app fails closed'

# --------------------------------------------------------------- Atomic Note
ATOMIC="$WORK/atomic"
mkdir "$ATOMIC"
printf '[moderate] synthetic task\n' >"$ATOMIC/.atomic_tasks"
printf 'old\tsynthetic done\n' >"$ATOMIC/.atomic_tasks.done"
printf '' >"$ATOMIC/.atomic_tasks.lock"
cp -- "$ATOMIC/.atomic_tasks" "$WORK/atomic.before"
APPS_ATOMIC="$WORK/apps-atomic.json"
make_apps "$APPS_ATOMIC" "{\"schema\":1,\"applications\":[{\"name\":\"atomic-note\",\"kind\":\"atomic-note\",\"consistency\":\"flock\",\"enabled\":true,\"required\":true,\"source\":\"$ATOMIC/.atomic_tasks\"}]}"
ATOMIC_STAGE="$("$APP_SNAPSHOT" prepare --applications "$APPS_ATOMIC" --staging-root "$WORK/stage")"
cmp -s -- "$ATOMIC/.atomic_tasks" "$ATOMIC_STAGE/applications/atomic-note/atomic_tasks" || fail 'Atomic Note task copy'
cmp -s -- "$ATOMIC/.atomic_tasks.done" "$ATOMIC_STAGE/applications/atomic-note/atomic_tasks.done" || fail 'Atomic Note done copy'
cmp -s -- "$ATOMIC/.atomic_tasks" "$WORK/atomic.before" || fail 'Atomic Note original changed'
note 'Atomic Note task/done data under app lock, original unchanged'

# ------------------------------------------------- native Screen Time adapter
SCREEN_TIME="$WORK/bin/screen-time"
cat >"$SCREEN_TIME" <<SH
#!$BASH_BIN
set -euo pipefail
to=""
while (( \$# > 0 )); do
  if [[ "\$1" == "--to" ]]; then to="\$2"; shift 2; else shift; fi
done
mkdir -p "\$to"
"$SQLITE" -batch "\$to/screen-time.db" 'CREATE TABLE synthetic(id INTEGER); INSERT INTO synthetic VALUES(1);'
SH
chmod 0755 "$SCREEN_TIME"
SCREEN_DB="$WORK/home/.local/state/screen-time/screen-time.db"
mkdir -p "$(dirname "$SCREEN_DB")"
"$SQLITE" -batch "$SCREEN_DB" 'CREATE TABLE synthetic(id INTEGER);'
APPS_SCREEN="$WORK/apps-screen.json"
make_apps "$APPS_SCREEN" "{\"schema\":1,\"applications\":[{\"name\":\"screen-time\",\"kind\":\"screen-time\",\"consistency\":\"sqlite-native\",\"enabled\":true,\"required\":true,\"command\":\"$SCREEN_TIME\",\"database\":\"$SCREEN_DB\",\"home\":\"$WORK/home\",\"stateDirectory\":\"$WORK/home/.local/state/screen-time\"}]}"
SCREEN_STAGE="$("$APP_SNAPSHOT" prepare --applications "$APPS_SCREEN" --staging-root "$WORK/stage")"
[[ "$("$SQLITE" -readonly -batch -noheader "$SCREEN_STAGE/applications/screen-time/screen-time.db" 'SELECT count(*) FROM synthetic;')" == 1 ]] ||
  fail 'Screen Time native adapter output'
note 'Screen Time native snapshot adapter'

# ----------------------------------------------------------------- Flatpak
FLAT="$WORK/flatpak-export"
mkdir "$FLAT"
printf 'synthetic app-owned export\n' >"$FLAT/export.txt"
APPS_FLATPAK="$WORK/apps-flatpak.json"
make_apps "$APPS_FLATPAK" "{\"schema\":1,\"applications\":[{\"name\":\"flatpak-app\",\"kind\":\"flatpak\",\"consistency\":\"manual-export\",\"enabled\":true,\"required\":true,\"appId\":\"org.example.Synthetic\",\"source\":\"$FLAT\",\"ownerApproved\":true,\"sourceIsExport\":true}]}"
FLAT_STAGE="$("$APP_SNAPSHOT" prepare --applications "$APPS_FLATPAK" --staging-root "$WORK/stage")"
[[ -f "$FLAT_STAGE/applications/flatpak-app/export.txt" ]] || fail 'Flatpak safe-export adapter'
note 'Flatpak explicit app ID + already-consistent owner-approved export; no live app-data copying'

# ---------------------------------------------------- stage cleanup on interruption
INTERRUPT="$WORK/bin/interrupt"
cat >"$INTERRUPT" <<SH
#!$BASH_BIN
set -u
printf 'staged\n' >"\$PWD/partial"
kill -INT "\$PPID"
sleep 1
SH
chmod 0755 "$INTERRUPT"
APPS_INTERRUPT="$WORK/apps-interrupt.json"
make_apps "$APPS_INTERRUPT" "{\"schema\":1,\"applications\":[{\"name\":\"interrupt\",\"kind\":\"custom\",\"consistency\":\"app-native\",\"enabled\":true,\"required\":true,\"command\":\"$INTERRUPT\",\"args\":[]}]}"
DATA_CALLED="$WORK/data-called"
DATA="$WORK/bin/fake-data"
cat >"$DATA" <<SH
#!$BASH_BIN
printf called >"$DATA_CALLED"
SH
chmod 0755 "$DATA"
INTERRUPT_STAGE="$WORK/interrupt-stage"
mkdir "$INTERRUPT_STAGE"
if "$APP_SNAPSHOT" backup --applications "$APPS_INTERRUPT" --staging-root "$INTERRUPT_STAGE" --data "$DATA" >/dev/null 2>&1; then
  fail 'interrupted backup succeeded'
fi
[[ ! -e "$DATA_CALLED" ]] || fail 'data called after interrupted hook'
if find "$INTERRUPT_STAGE" -mindepth 1 -maxdepth 1 -name 'run.*' | grep -q .; then
  fail 'staging not cleaned after interruption'
fi
note 'stage cleanup after interruption; no source cleanup; no backup on failed hook'

printf 'all C03 synthetic application snapshot checks passed\n'
