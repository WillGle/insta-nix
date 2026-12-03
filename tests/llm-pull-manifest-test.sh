#!/usr/bin/env bash
set -euo pipefail

llm_pull="${LLM_PULL:?LLM_PULL is required}"
fake_curl="${FAKE_CURL:?FAKE_CURL is required}"
fake_df="${FAKE_DF:?FAKE_DF is required}"

work_root="$(mktemp -d)"
trap 'rm -rf "$work_root"' EXIT

REV=1111111111111111111111111111111111111111
OTHER_REV=2222222222222222222222222222222222222222

case_dir=""
manifest=""
model_root=""
models=""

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
    echo "--- $file ---" >&2
    cat "$file" >&2 || true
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
  run_command_expect "$expected" "$llm_pull" "$@"
}

new_case() {
  local name="$1"
  case_dir="$work_root/$name"
  mkdir -p "$case_dir/hf/files" "$case_dir/models" "$case_dir/home"
  : >"$case_dir/hf/download.log"
  manifest="$case_dir/manifest.json"
  model_root="$case_dir/models"
  models="$model_root"

  export HOME="$case_dir/home"
  export LLM_MODELS_DIR="$model_root"
  export LLM_PULL_CURL="$fake_curl"
  export LLM_PULL_DF="$fake_df"
  export FAKE_HF_ROOT="$case_dir/hf"
  export FAKE_HF_LOG="$case_dir/hf/download.log"
  export FAKE_DF_AVAILABLE=1000000000
  unset FAKE_HF_CORRUPT FAKE_HF_FAIL FAKE_HF_METADATA_FAIL FAKE_HF_DELAY FAKE_DF_FAIL
  unset LLM_PULL_VAULT_MOUNTPOINT LLM_PULL_VAULT_DEVICE
}

add_payload() {
  local path="$1"
  local content="$2"
  mkdir -p -- "$(dirname -- "$FAKE_HF_ROOT/files/$path")"
  printf '%s' "$content" >"$FAKE_HF_ROOT/files/$path"
}

payload_sha() {
  sha256sum "$FAKE_HF_ROOT/files/$1" | awk '{ print $1 }'
}

payload_size() {
  stat -c %s "$FAKE_HF_ROOT/files/$1"
}

build_metadata() {
  local siblings="$case_dir/siblings.jsonl"
  local path
  local sha
  local size

  : >"$siblings"
  for path in "$@"; do
    sha="$(payload_sha "$path")"
    size="$(payload_size "$path")"
    jq -nc --arg f "$path" --arg s "$sha" --argjson z "$size" \
      '{rfilename: $f, size: $z, lfs: {sha256: $s, size: $z}}' >>"$siblings"
  done
  jq -s --arg rev "$REV" '{sha: $rev, siblings: .}' "$siblings" >"$FAKE_HF_ROOT/metadata.json"
}

write_model_manifest() {
  local destination="$1"
  shift
  local files_jsonl="$case_dir/manifest-files.jsonl"
  local path
  local sha
  local size
  local files

  : >"$files_jsonl"
  for path in "$@"; do
    sha="$(payload_sha "$path")"
    size="$(payload_size "$path")"
    jq -nc --arg f "$path" --arg s "$sha" --argjson z "$size" \
      '{path: $f, sha256: $s, size: $z}' >>"$files_jsonl"
  done
  files="$(jq -s '.' "$files_jsonl")"
  jq -n \
    --arg root "$model_root" \
    --arg dest "$destination" \
    --arg rev "$REV" \
    --argjson files "$files" \
    '{
      schema: 1,
      modelRoot: $root,
      models: [
        {
          name: "tiny",
          repository: "fixture/tiny-GGUF",
          revision: $rev,
          quantization: "Q4_K_M",
          destination: $dest,
          enable: true,
          files: $files
        }
      ]
    }' >"$manifest"
}

download_count() {
  grep -Fc -- "download " "$FAKE_HF_LOG" || true
}

# 1. Plan reports the selected model, missing files, and available space without
#    creating the destination or downloading anything.
new_case plan
add_payload tiny.gguf "payload one"
build_metadata tiny.gguf
write_model_manifest "$models/tiny" tiny.gguf
run_expect 0 --plan --manifest "$manifest"
assert_contains "$case_dir/stdout" "model: tiny"
assert_contains "$case_dir/stdout" "missing:"
assert_contains "$case_dir/stdout" "tiny.gguf"
assert_contains "$case_dir/stdout" "space: ok"
assert_eq "$(download_count)" "0" "plan downloaded a payload"
[ ! -e "$models/tiny" ] || die "plan created the model destination"

# 2. Apply downloads, verifies, and publishes the exact pinned file; a second
#    apply is a no-op.
new_case apply
add_payload tiny.gguf "payload one"
build_metadata tiny.gguf
write_model_manifest "$models/tiny" tiny.gguf
run_expect 0 --apply --manifest "$manifest"
final="$models/tiny/tiny.gguf"
[ -f "$final" ] || die "apply did not publish the model file"
assert_eq "$(cat "$final")" "payload one" "published payload"
[ ! -e "$final.$REV.part" ] || die "apply left a partial file behind"
assert_eq "$(download_count)" "1" "apply download count"
assert_contains "$FAKE_HF_LOG" "download tiny.gguf offset=0"
run_expect 0 --apply --manifest "$manifest"
assert_eq "$(download_count)" "1" "second apply downloaded again"
assert_contains "$case_dir/stdout" "verified"

# 3. Every shard in the declared set is downloaded; a manifest with a missing
#    shard fails before any network or disk access.
new_case shards
add_payload shard-00001-of-00002.gguf "shard one"
add_payload shard-00002-of-00002.gguf "shard two"
build_metadata shard-00001-of-00002.gguf shard-00002-of-00002.gguf
write_model_manifest "$models/tiny" shard-00001-of-00002.gguf shard-00002-of-00002.gguf
run_expect 0 --apply --manifest "$manifest"
[ -f "$models/tiny/shard-00001-of-00002.gguf" ] || die "first shard missing"
[ -f "$models/tiny/shard-00002-of-00002.gguf" ] || die "second shard missing"
assert_eq "$(download_count)" "2" "shard download count"
write_model_manifest "$models/missing-shard" shard-00001-of-00002.gguf
run_expect 2 --plan --manifest "$manifest"
assert_contains "$case_dir/stderr" "missing shard 2-of-2"
assert_eq "$(download_count)" "2" "missing shard contacted the network"

# 4. A corrupt payload fails checksum verification, is not published, and keeps
#    the partial file for inspection.
new_case bad-checksum
add_payload tiny.gguf "payload one"
build_metadata tiny.gguf
write_model_manifest "$models/tiny" tiny.gguf
FAKE_HF_CORRUPT=tiny.gguf run_expect 1 --apply --manifest "$manifest"
assert_contains "$case_dir/stderr" "checksum mismatch"
[ ! -e "$models/tiny/tiny.gguf" ] || die "corrupt payload was published"
[ -f "$models/tiny/tiny.gguf.$REV.part" ] || die "checksum failure discarded the partial file"

# 5. An artifact absent from the pinned revision is rejected.
new_case missing-artifact
add_payload tiny.gguf "payload one"
jq -n --arg rev "$REV" '{sha: $rev, siblings: []}' >"$FAKE_HF_ROOT/metadata.json"
write_model_manifest "$models/tiny" tiny.gguf
run_expect 1 --plan --manifest "$manifest"
assert_contains "$case_dir/stderr" "artifact missing from pinned revision"

# 6. Metadata reporting a different revision is rejected instead of following a
#    moving branch.
new_case wrong-revision
add_payload tiny.gguf "payload one"
build_metadata tiny.gguf
jq --arg rev "$OTHER_REV" '.sha = $rev' "$FAKE_HF_ROOT/metadata.json" >"$case_dir/metadata.json"
mv "$case_dir/metadata.json" "$FAKE_HF_ROOT/metadata.json"
write_model_manifest "$models/tiny" tiny.gguf
run_expect 1 --plan --manifest "$manifest"
assert_contains "$case_dir/stderr" "does not match upstream"

# 7. An upstream artifact without a SHA-256 cannot be verified and is rejected.
new_case no-upstream-hash
add_payload tiny.gguf "payload one"
build_metadata tiny.gguf
jq '.siblings[0].lfs = {}' "$FAKE_HF_ROOT/metadata.json" >"$case_dir/metadata.json"
mv "$case_dir/metadata.json" "$FAKE_HF_ROOT/metadata.json"
write_model_manifest "$models/tiny" tiny.gguf
run_expect 1 --plan --manifest "$manifest"
assert_contains "$case_dir/stderr" "no upstream SHA-256"

# 8. Insufficient space is reported by plan and blocks apply before writing.
new_case full-disk
add_payload tiny.gguf "payload one"
build_metadata tiny.gguf
write_model_manifest "$models/tiny" tiny.gguf
FAKE_DF_AVAILABLE=0 run_expect 0 --plan --manifest "$manifest"
assert_contains "$case_dir/stdout" "space: insufficient"
FAKE_DF_AVAILABLE=0 run_expect 4 --apply --manifest "$manifest"
assert_contains "$case_dir/stderr" "insufficient space"
[ ! -e "$models/tiny" ] || die "insufficient-space apply created the destination"

# 9. A declared Vault destination with no mounted device is blocked.
new_case vault-unmounted
model_root="$case_dir/vault/models"
models="$model_root"
add_payload tiny.gguf "payload one"
build_metadata tiny.gguf
write_model_manifest "$models/tiny" tiny.gguf
export LLM_PULL_VAULT_MOUNTPOINT="$case_dir/vault"
export LLM_PULL_VAULT_DEVICE="$case_dir/not-a-block-device"
run_expect 3 --plan --manifest "$manifest"
assert_contains "$case_dir/stderr" "Vault is not mounted"

# 10. A configured device that is not the mounted Vault source is blocked too.
new_case vault-wrong
model_root="$case_dir/vault/models"
models="$model_root"
add_payload tiny.gguf "payload one"
build_metadata tiny.gguf
write_model_manifest "$models/tiny" tiny.gguf
touch "$case_dir/wrong-device"
export LLM_PULL_VAULT_MOUNTPOINT="$case_dir/vault"
export LLM_PULL_VAULT_DEVICE="$case_dir/wrong-device"
run_expect 3 --apply --manifest "$manifest"
assert_contains "$case_dir/stderr" "Vault is not mounted"

# 11. A declared Vault path that is a symlink escaping the mountpoint is a path
#     alias and is refused.
new_case vault-alias
mkdir -p "$case_dir/vault" "$case_dir/elsewhere"
ln -s "$case_dir/elsewhere" "$case_dir/vault/models"
model_root="$case_dir/vault/models"
models="$model_root"
add_payload tiny.gguf "payload one"
build_metadata tiny.gguf
write_model_manifest "$models/tiny" tiny.gguf
export LLM_PULL_VAULT_MOUNTPOINT="$case_dir/vault"
export LLM_PULL_VAULT_DEVICE="$case_dir/not-a-block-device"
run_expect 3 --plan --manifest "$manifest"
assert_contains "$case_dir/stderr" "resolves outside"

# 12. A non-Vault model root may itself be a symlink; destinations are
#     canonicalized and written to the resolved path.
new_case root-symlink
mkdir -p "$case_dir/real-models"
ln -s "$case_dir/real-models" "$case_dir/linked-models"
model_root="$case_dir/linked-models"
models="$model_root"
add_payload tiny.gguf "payload one"
build_metadata tiny.gguf
write_model_manifest "$models/tiny" tiny.gguf
run_expect 0 --apply --manifest "$manifest"
[ -f "$case_dir/real-models/tiny/tiny.gguf" ] || die "symlinked model root was not canonicalized"

# 13. A resumed download appends from the existing partial file instead of
#     restarting.
new_case resume
add_payload tiny.gguf "0123456789abcdef"
build_metadata tiny.gguf
write_model_manifest "$models/tiny" tiny.gguf
mkdir -p "$models/tiny"
printf '0123' >"$models/tiny/tiny.gguf.$REV.part"
run_expect 0 --plan --manifest "$manifest"
assert_contains "$case_dir/stdout" "tiny.gguf (4 of 16 bytes)"
run_expect 0 --apply --manifest "$manifest"
assert_eq "$(cat "$models/tiny/tiny.gguf")" "0123456789abcdef" "resumed payload"
assert_contains "$FAKE_HF_LOG" "download tiny.gguf offset=4"

# 14. An existing destination file with the wrong contents is never overwritten.
new_case existing-mismatch
add_payload tiny.gguf "expected payload"
build_metadata tiny.gguf
write_model_manifest "$models/tiny" tiny.gguf
mkdir -p "$models/tiny"
printf 'wrong payload!!!' >"$models/tiny/tiny.gguf"
run_expect 5 --apply --manifest "$manifest"
assert_contains "$case_dir/stderr" "differs from revision"
assert_eq "$(cat "$models/tiny/tiny.gguf")" "wrong payload!!!" "mismatched file was overwritten"
assert_eq "$(download_count)" "0" "mismatched file was downloaded over"

# 15. Unmanaged files in the destination are retained.
new_case retention
add_payload tiny.gguf "payload one"
build_metadata tiny.gguf
write_model_manifest "$models/tiny" tiny.gguf
mkdir -p "$models/tiny"
printf 'unmanaged\n' >"$models/tiny/other.gguf"
run_expect 0 --apply --manifest "$manifest"
[ -f "$models/tiny/other.gguf" ] || die "unmanaged model file was removed"
assert_eq "$(cat "$models/tiny/other.gguf")" "unmanaged" "unmanaged file content changed"

# 16. Disabled records are not selected, and explicitly naming one fails.
new_case disabled
add_payload tiny.gguf "payload one"
build_metadata tiny.gguf
write_model_manifest "$models/tiny" tiny.gguf
jq '.models[0].enable = false' "$manifest" >"$case_dir/disabled.json"
mv "$case_dir/disabled.json" "$manifest"
run_expect 0 --apply --manifest "$manifest"
assert_contains "$case_dir/stdout" "no enabled models"
[ ! -e "$models/tiny" ] || die "disabled model created its destination"
run_expect 2 --apply --manifest "$manifest" --model tiny
assert_contains "$case_dir/stderr" "is disabled"
run_expect 2 --apply --manifest "$manifest" --model absent
assert_contains "$case_dir/stderr" "unknown model"

# 17. Manifest selection never falls back to another quantization.
new_case no-fallback
add_payload tiny-Q4_K_M.gguf "wanted quant"
add_payload tiny-Q8_0.gguf "other quant"
build_metadata tiny-Q4_K_M.gguf tiny-Q8_0.gguf
write_model_manifest "$models/tiny" tiny-Q4_K_M.gguf
run_expect 0 --apply --manifest "$manifest"
[ -f "$models/tiny/tiny-Q4_K_M.gguf" ] || die "pinned quantization was not downloaded"
[ ! -e "$models/tiny/tiny-Q8_0.gguf" ] || die "unrequested quantization was downloaded"
assert_eq "$(download_count)" "1" "fallback quant was fetched"

# 18. Concurrent applies serialize on the per-model lock and do not duplicate
#     downloads.
new_case concurrent
add_payload one.gguf "first payload"
add_payload two.gguf "second payload"
build_metadata one.gguf two.gguf
write_model_manifest "$models/tiny" one.gguf two.gguf
FAKE_HF_DELAY=0.3 "$llm_pull" --apply --manifest "$manifest" \
  >"$case_dir/apply1.out" 2>"$case_dir/apply1.err" &
pid=$!
for _ in $(seq 1 200); do
  grep -Fq -- "download " "$FAKE_HF_LOG" 2>/dev/null && break
  sleep 0.05
done
grep -Fq -- "download " "$FAKE_HF_LOG" || die "first concurrent apply did not start"
run_expect 0 --apply --manifest "$manifest"
if ! wait "$pid"; then
  cat "$case_dir/apply1.out" >&2 || true
  cat "$case_dir/apply1.err" >&2 || true
  die "first concurrent apply failed"
fi
assert_eq "$(download_count)" "2" "concurrent apply downloaded files more than once"

# 19. Invalid manifests fail closed with the usage/manifest exit code.
new_case invalid-manifest
add_payload tiny.gguf "payload one"
build_metadata tiny.gguf
write_model_manifest "$models/tiny" tiny.gguf
jq '.schema = 2' "$manifest" >"$case_dir/schema.json"
mv "$case_dir/schema.json" "$manifest"
run_expect 2 --plan --manifest "$manifest"
assert_contains "$case_dir/stderr" "invalid manifest"
write_model_manifest "$models/tiny" tiny.gguf
jq --arg dest "$case_dir/outside/tiny" '.models[0].destination = $dest' "$manifest" >"$case_dir/escape.json"
mv "$case_dir/escape.json" "$manifest"
run_expect 2 --plan --manifest "$manifest"
assert_contains "$case_dir/stderr" "escapes model root"
write_model_manifest "$models/tiny" tiny.gguf
jq '.models[0].files[0].path = "../tiny.gguf"' "$manifest" >"$case_dir/traversal.json"
mv "$case_dir/traversal.json" "$manifest"
run_expect 2 --plan --manifest "$manifest"
assert_contains "$case_dir/stderr" "unsafe file path"
run_expect 2 --plan --manifest "$case_dir/missing.json"
assert_contains "$case_dir/stderr" "cannot read manifest"

# 20. Metadata/network failures are reported as download failures, not usage
#     errors.
new_case metadata-failure
add_payload tiny.gguf "payload one"
build_metadata tiny.gguf
write_model_manifest "$models/tiny" tiny.gguf
FAKE_HF_METADATA_FAIL=1 run_expect 1 --plan --manifest "$manifest"
assert_contains "$case_dir/stderr" "failed to read HuggingFace metadata"

# 21. Legacy repo mode still supports dry runs and real downloads against the
#     pinned upstream revision returned by metadata.
new_case legacy
add_payload tiny-Q4_K_M.gguf "legacy payload"
build_metadata tiny-Q4_K_M.gguf
run_expect 0 --dry-run fixture/tiny-GGUF Q4_K_M
assert_contains "$case_dir/stdout" "(dry-run) would download:"
assert_contains "$case_dir/stdout" "https://huggingface.co/fixture/tiny-GGUF/resolve/$REV/tiny-Q4_K_M.gguf"
assert_eq "$(download_count)" "0" "legacy dry-run downloaded a payload"
run_expect 0 fixture/tiny-GGUF Q4_K_M
legacy_final="$models/fixture/tiny-GGUF/tiny-Q4_K_M.gguf"
[ -f "$legacy_final" ] || die "legacy mode did not download the model"
assert_eq "$(cat "$legacy_final")" "legacy payload" "legacy payload"
[ -L "$HOME/.cache/llmfit/models/tiny-Q4_K_M.gguf" ] || die "legacy mode did not link the llmfit cache"

echo "llm-pull manifest tests passed"
