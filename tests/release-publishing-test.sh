#!/usr/bin/env bash
# Synthetic D02 tests. No production upload, no real key, no tag, no commit.
set -euo pipefail
umask 077

EXPORT_FIXTURE=""
FIXTURE_SYSTEM=""
if (( $# > 0 )); then
  [[ $# -eq 4 && "$1" == --export-fixture && "$3" == --system ]] || exit 2
  EXPORT_FIXTURE="$2"
  FIXTURE_SYSTEM="$4"
  [[ "$EXPORT_FIXTURE" == /var/lib/d05-signed-* && ! -e "$EXPORT_FIXTURE" ]] || exit 2
  [[ "$FIXTURE_SYSTEM" =~ ^/nix/store/[a-z0-9]{32}-nixos-system-[^/[:space:]]+$ ]] || exit 2
fi

if [[ -z "${REPO_ROOT:-}" ]]; then
  REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
fi
WORK="$(mktemp -d "${TMPDIR:-/tmp}/insta-d02.XXXXXX")"
trap 'rm -rf -- "$WORK"' EXIT
BUNDLE="$WORK/bundle"
STORE="$WORK/store"
KEY="$WORK/key"
ALLOWED="$WORK/allowed_signers"
NAMESPACE=insta-nix-release
IDENTITY=d02-test
mkdir -p "$BUNDLE" "$STORE"
: > "$BUNDLE/closure.nar"
printf 'synthetic source bundle\n' > "$BUNDLE/source.bundle"
COMMIT=1111111111111111111111111111111111111111
SYSTEM="${FIXTURE_SYSTEM:-/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-nixos-system-test}"
ROOT=b5f0913c-4e19-4a52-a106-09a3198567da
ESP=63BC-338F
VAULT=4c4083c8-9147-4c51-ab4a-8d374f4d9316
printf '%s\n' "$COMMIT" laptop "$SYSTEM" "/dev/disk/by-uuid/$ROOT" "/dev/disk/by-uuid/$ESP" "/dev/disk/by-uuid/$VAULT" > "$BUNDLE/release"
cat > "$BUNDLE/inventory.json" <<EOF
{
  "schemaVersion": 1,
  "kind": "insta-nix-inventory-sidecar",
  "inventory": {
    "schemaVersion": 1, "hostId": "laptop", "profile": "laptop",
    "architecture": "x86_64-linux",
    "rootFsUuid": "$ROOT", "espFatVolumeUuid": "$ESP", "vaultFsUuid": "$VAULT",
    "noAutomaticDiskMutation": true, "revalidateBeforeDiskMutation": true,
    "controller": { "keyIncluded": false }
  },
  "identity": {
    "schemaVersion": 1, "hostId": "laptop", "profile": "laptop",
    "architecture": "x86_64-linux", "rootFsUuid": "$ROOT",
    "espFatVolumeUuid": "$ESP", "vaultFsUuid": "$VAULT"
  }
}
EOF
jq -n --arg commit "$COMMIT" '
  ["static-validation","build-laptop-base","build-laptop","vm-storage","vm-e2e",
   "runtime-smoke","tool-paths","runtime-loading","python-pip","uv-version","npm-version",
   "node-version","node-execute","native-extension","rustc-version","cargo-version",
   "rust-compile","rust-execute","cxx-compile","cxx-execute","restic-init","restic-backup",
   "restic-check","restic-snapshot-id","restic-restore","restic-byte-compare"] |
  {schema:1,commit:$commit,profiles:["laptop-base","laptop"],architecture:"x86_64-linux",
   overall:"pass",checks:map({id:.,required:true,status:"pass"})}
' > "$BUNDLE/validation-report.json"
(cd "$BUNDLE" && sha256sum closure.nar source.bundle release inventory.json > SHA256SUMS)
MANIFEST_SHA="$(sha256sum "$BUNDLE/SHA256SUMS" | awk '{print $1}')"
ssh-keygen -q -t ed25519 -N '' -f "$KEY"
printf '%s ssh-ed25519 %s\n' "$IDENTITY" "$(cut -d ' ' -f2 < "$KEY.pub")" > "$ALLOWED"
TRUST_SHA="$(sha256sum "$ALLOWED" | awk '{print $1}')"
# Build signed release.json and sign both signed files.
jq -n \
  --arg commit "$COMMIT" --arg system "$SYSTEM" --arg manifest "$MANIFEST_SHA" \
  --arg root "$ROOT" --arg esp "$ESP" --arg vault "$VAULT" \
  --argjson validation "$(cat "$BUNDLE/validation-report.json")" \
  '{schema:1,sourceRevision:$commit,commit:$commit,tag:"release-stable-test",
    hostProfile:"laptop",profile:"laptop",architecture:"x86_64-linux",
    systemStorePath:$system,manifestDigest:$manifest,validationReport:$validation,
    inventoryBinding:{schemaVersion:1,hostId:"laptop",profile:"laptop",architecture:"x86_64-linux",rootFsUuid:$root,espFatVolumeUuid:$esp,vaultFsUuid:$vault},
    artifactSize:0,sourceBundle:"source.bundle",release:"release",inventory:"inventory.json",manifest:"SHA256SUMS"}' > "$BUNDLE/release.json"
ARTIFACT_SIZE="$(stat -c %s "$BUNDLE/closure.nar"; stat -c %s "$BUNDLE/source.bundle"; stat -c %s "$BUNDLE/release"; stat -c %s "$BUNDLE/inventory.json")"
ARTIFACT_SIZE="$(printf '%s\n' "$ARTIFACT_SIZE" | awk '{s+=$1}END{print s+0}')"
jq --argjson artifactSize "$ARTIFACT_SIZE" '.artifactSize=$artifactSize' "$BUNDLE/release.json" > "$BUNDLE/release.json.new"
mv "$BUNDLE/release.json.new" "$BUNDLE/release.json"
resign() { rm -f "$1.sig"; ssh-keygen -q -Y sign -f "$KEY" -n "$NAMESPACE" "$1"; }
resign "$BUNDLE/SHA256SUMS"
resign "$BUNDLE/release.json"

if [[ -n "$EXPORT_FIXTURE" ]]; then
  mkdir "$EXPORT_FIXTURE"
  cp -a "$BUNDLE" "$EXPORT_FIXTURE/bundle"
  cp "$ALLOWED" "$EXPORT_FIXTURE/allowed-signers"
  printf '%s\n' "$MANIFEST_SHA" > "$EXPORT_FIXTURE/manifest-sha256"
  exit 0
fi

VERIFY=(bash "$REPO_ROOT/scripts/verify-release.sh" --bundle "$BUNDLE" --schema 1 --signed
  --trust-anchor "$ALLOWED" --trust-anchor-sha256 "$TRUST_SHA" --identity "$IDENTITY"
  --namespace "$NAMESPACE" --manifest-digest "$MANIFEST_SHA" --expected-sha "$COMMIT"
  --expected-tag release-stable-test --expected-profile laptop --expected-architecture x86_64-linux)
"${VERIFY[@]}"
mkdir "$WORK/mock-bin"
REAL_SHA="$(command -v sha256sum)"
cp "$BUNDLE/SHA256SUMS" "$WORK/pinned-manifest"
cat > "$WORK/mock-bin/sha256sum" <<'EOF'
#!/usr/bin/env bash
if [[ $# -eq 0 && ! -e "$MOCK_MARK" ]]; then
  result="$("$REAL_SHA")"
  : > "$MOCK_MARK"
  grep -v '  closure.nar$' "$MANIFEST_PATH" > "$MANIFEST_PATH.changed"
  mv "$MANIFEST_PATH.changed" "$MANIFEST_PATH"
  printf '%s\n' "$result"
else
  exec "$REAL_SHA" "$@"
fi
EOF
chmod +x "$WORK/mock-bin/sha256sum"
sed -i "1c #!$BASH" "$WORK/mock-bin/sha256sum"
PATH="$WORK/mock-bin:$PATH" REAL_SHA="$REAL_SHA" MOCK_MARK="$WORK/manifest-swapped" \
  MANIFEST_PATH="$BUNDLE/SHA256SUMS" "${VERIFY[@]}"
mv "$WORK/pinned-manifest" "$BUNDLE/SHA256SUMS"
mkdir "$WORK/ssh-mock"
REAL_SSH_KEYGEN="$(command -v ssh-keygen)"
cp "$BUNDLE/release.json" "$WORK/pinned-release.json"
cat > "$WORK/ssh-mock/ssh-keygen" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == *release.json.sig* && ! -e "$MOCK_MARK" ]]; then
  "$REAL_SSH_KEYGEN" "$@" || exit $?
  : > "$MOCK_MARK"
  jq '.validationReport.overall = "fail"' "$METADATA_PATH" > "$METADATA_PATH.changed"
  mv "$METADATA_PATH.changed" "$METADATA_PATH"
else
  exec "$REAL_SSH_KEYGEN" "$@"
fi
EOF
chmod +x "$WORK/ssh-mock/ssh-keygen"
sed -i "1c #!$BASH" "$WORK/ssh-mock/ssh-keygen"
PATH="$WORK/ssh-mock:$PATH" REAL_SSH_KEYGEN="$REAL_SSH_KEYGEN" MOCK_MARK="$WORK/metadata-swapped" \
  METADATA_PATH="$BUNDLE/release.json" "${VERIFY[@]}"
mv "$WORK/pinned-release.json" "$BUNDLE/release.json"
notok() {
  local label="$1"; shift
  if "$@" >/dev/null 2>&1; then printf 'unexpectedly accepted: %s\n' "$label" >&2; exit 1; fi
}

notok wrong-digest "${VERIFY[@]/"$MANIFEST_SHA"/0000000000000000000000000000000000000000000000000000000000000000}"
notok wrong-sha "${VERIFY[@]/"$COMMIT"/2222222222222222222222222222222222222222}"
notok wrong-profile "${VERIFY[@]/laptop/laptop-base}"
notok wrong-architecture "${VERIFY[@]/x86_64-linux/aarch64-linux}"

cp "$BUNDLE/SHA256SUMS.sig" "$WORK/SHA256SUMS.sig.bak"
cp "$BUNDLE/SHA256SUMS.sig" "$BUNDLE/SHA256SUMS.sig.orig"
tr 'A-Za-z' 'N-ZA-Mn-za-m' < "$BUNDLE/SHA256SUMS.sig.orig" > "$BUNDLE/SHA256SUMS.sig"
rm "$BUNDLE/SHA256SUMS.sig.orig"
notok wrong-signature "${VERIFY[@]}"
mv "$WORK/SHA256SUMS.sig.bak" "$BUNDLE/SHA256SUMS.sig"
cp "$BUNDLE/release.json" "$WORK/release.json.bak"
printf ' ' >> "$BUNDLE/release.json"
notok tampered-release-json "${VERIFY[@]}"
mv "$WORK/release.json.bak" "$BUNDLE/release.json"

# Wrong key: re-sign with an untrusted synthetic key.
ssh-keygen -q -t ed25519 -N '' -f "$WORK/wrong-key"
cp "$BUNDLE/SHA256SUMS.sig" "$WORK/SHA256SUMS.sig.bak"
rm "$BUNDLE/SHA256SUMS.sig"
rm -f "$BUNDLE/SHA256SUMS.sig"; ssh-keygen -q -Y sign -f "$WORK/wrong-key" -n "$NAMESPACE" "$BUNDLE/SHA256SUMS"
notok wrong-key "${VERIFY[@]}"
mv "$WORK/SHA256SUMS.sig.bak" "$BUNDLE/SHA256SUMS.sig"
notok wrong-trust-anchor-pin "${VERIFY[@]/"$TRUST_SHA"/0000000000000000000000000000000000000000000000000000000000000000}"

# Wrong inventory binding.
cp "$BUNDLE/release.json" "$WORK/release.json.bak"
jq '.inventoryBinding.rootFsUuid="22222222-2222-4222-8222-222222222222"' "$BUNDLE/release.json" > "$BUNDLE/release.json.new"
mv "$BUNDLE/release.json.new" "$BUNDLE/release.json"
resign "$BUNDLE/release.json"
notok wrong-inventory "${VERIFY[@]}"
mv "$WORK/release.json.bak" "$BUNDLE/release.json"
resign "$BUNDLE/release.json"

# Failed CI evidence.
cp "$BUNDLE/release.json" "$WORK/release.json.bak"
jq '.validationReport.overall="fail"' "$BUNDLE/release.json" > "$BUNDLE/release.json.new"
mv "$BUNDLE/release.json.new" "$BUNDLE/release.json"
resign "$BUNDLE/release.json"
notok failed-ci "${VERIFY[@]}"
mv "$WORK/release.json.bak" "$BUNDLE/release.json"
resign "$BUNDLE/release.json"

# Signed reports that omit, duplicate, or downgrade a required check fail.
for mutation in 'del(.validationReport.checks[0])' \
  '.validationReport.checks += [.validationReport.checks[0]]' \
  '.validationReport.checks[0].required=false' \
  '.validationReport.profiles=["laptop"]'; do
  cp "$BUNDLE/release.json" "$WORK/release.json.bak"
  jq "$mutation" "$BUNDLE/release.json" > "$BUNDLE/release.json.new"
  mv "$BUNDLE/release.json.new" "$BUNDLE/release.json"
  resign "$BUNDLE/release.json"
  notok invalid-validation-report "${VERIFY[@]}"
  mv "$WORK/release.json.bak" "$BUNDLE/release.json"
  resign "$BUNDLE/release.json"
done
cp "$BUNDLE/validation-report.json" "$WORK/validation-report.json.bak"
jq '.checks=[]' "$BUNDLE/validation-report.json" > "$BUNDLE/validation-report.json.new"
mv "$BUNDLE/validation-report.json.new" "$BUNDLE/validation-report.json"
notok mismatched-validation-report "${VERIFY[@]}"
mv "$WORK/validation-report.json.bak" "$BUNDLE/validation-report.json"

# Missing file.
cp "$BUNDLE/inventory.json" "$WORK/inventory.json.bak"
rm "$BUNDLE/inventory.json"
notok missing-file "${VERIFY[@]}"
mv "$WORK/inventory.json.bak" "$BUNDLE/inventory.json"

# Incomplete upload / no silent legacy fallback.
cp "$BUNDLE/SHA256SUMS.sig" "$WORK/SHA256SUMS.sig.bak"
rm "$BUNDLE/SHA256SUMS.sig"
notok incomplete-upload "${VERIFY[@]}"
mv "$WORK/SHA256SUMS.sig.bak" "$BUNDLE/SHA256SUMS.sig"

# Explicit legacy digest-only mode remains available for prior three-entry format.
LEGACY="$WORK/legacy"; mkdir "$LEGACY"
: > "$LEGACY/closure.nar"; printf source > "$LEGACY/source.bundle"
printf '%s\n' "$COMMIT" laptop "$SYSTEM" /dev/disk/by-uuid/aaaa /dev/disk/by-uuid/bbbb - > "$LEGACY/release"
(cd "$LEGACY" && sha256sum closure.nar source.bundle release > SHA256SUMS)
LEGACY_SHA="$(sha256sum "$LEGACY/SHA256SUMS" | awk '{print $1}')"
bash "$REPO_ROOT/scripts/verify-release.sh" --bundle "$LEGACY" --schema 1 --legacy-digest-only \
  --manifest-digest "$LEGACY_SHA" --expected-sha "$COMMIT" --expected-profile laptop --expected-architecture x86_64-linux
grep -v '  closure.nar$' "$LEGACY/SHA256SUMS" > "$LEGACY/SHA256SUMS.incomplete"
mv "$LEGACY/SHA256SUMS.incomplete" "$LEGACY/SHA256SUMS"
INCOMPLETE_SHA="$(sha256sum "$LEGACY/SHA256SUMS" | awk '{print $1}')"
notok missing-closure-entry bash "$REPO_ROOT/scripts/verify-release.sh" --bundle "$LEGACY" --schema 1 --legacy-digest-only \
  --manifest-digest "$INCOMPLETE_SHA" --expected-sha "$COMMIT" --expected-profile laptop --expected-architecture x86_64-linux
notok no-fallback "${VERIFY[@]/"$TRUST_SHA"/0000000000000000000000000000000000000000000000000000000000000000}"

# Atomic local publication, complete verification, marker, duplicate/repeated refusal.
PUBLISH=(bash "$REPO_ROOT/scripts/publish-release.sh" --bundle "$BUNDLE" --store "$STORE" --release-id d02-test
  --schema 1 --signed --approve-publish --trust-anchor "$ALLOWED" --trust-anchor-sha256 "$TRUST_SHA"
  --identity "$IDENTITY" --namespace "$NAMESPACE" --expected-sha "$COMMIT" --expected-tag release-stable-test
  --expected-profile laptop --expected-architecture x86_64-linux)
mkdir "$WORK/copy-mock"
REAL_CP="$(command -v cp)"
"$REAL_CP" "$BUNDLE/release.json" "$WORK/release-before-copy"
cat > "$WORK/copy-mock/cp" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == -a && ! -e "$MOCK_MARK" ]]; then
  : > "$MOCK_MARK"
  jq '.validationReport.overall = "fail"' "$COPY_BUNDLE/release.json" > "$COPY_BUNDLE/release.json.changed"
  mv "$COPY_BUNDLE/release.json.changed" "$COPY_BUNDLE/release.json"
  "$REAL_CP" "$@"
  "$REAL_CP" "$ORIGINAL_JSON" "$COPY_BUNDLE/release.json"
else
  exec "$REAL_CP" "$@"
fi
EOF
chmod +x "$WORK/copy-mock/cp"
sed -i "1c #!$BASH" "$WORK/copy-mock/cp"
notok changed-signed-metadata env PATH="$WORK/copy-mock:$PATH" REAL_CP="$REAL_CP" \
  MOCK_MARK="$WORK/copy-swapped" COPY_BUNDLE="$BUNDLE" ORIGINAL_JSON="$WORK/release-before-copy" "${PUBLISH[@]}"
[[ ! -e "$STORE/d02-test/PUBLISHED" ]]
"${PUBLISH[@]}" --dry-run
"${PUBLISH[@]}"
[[ -f "$STORE/d02-test/PUBLISHED" ]]
[[ -f "$STORE/d02-test/SHA256SUMS.sig" && -f "$STORE/d02-test/release.json.sig" ]]
notok duplicate-release "${PUBLISH[@]}"
notok repeated-publishing "${PUBLISH[@]}"
[[ -f "$STORE/d02-test/PUBLISHED" ]]
# Incomplete temporary publication cannot be overwritten.
mkdir "$STORE/.tmp-incomplete.XXXX"
notok incomplete-upload bash "$REPO_ROOT/scripts/publish-release.sh" --bundle "$BUNDLE" --store "$STORE" --release-id incomplete \
  --schema 1 --signed --approve-publish --trust-anchor "$ALLOWED" --trust-anchor-sha256 "$TRUST_SHA" \
  --identity "$IDENTITY" --namespace "$NAMESPACE" --expected-sha "$COMMIT" --expected-tag release-stable-test \
  --expected-profile laptop --expected-architecture x86_64-linux

# Failed build/no artifact cannot publish; no baseline is removed.
notok failed-build bash "$REPO_ROOT/scripts/publish-release.sh" --bundle "$WORK/no-such-build" --store "$STORE" --release-id failed-build \
  --schema 1 --signed --approve-publish --trust-anchor "$ALLOWED" --trust-anchor-sha256 "$TRUST_SHA" \
  --identity "$IDENTITY" --namespace "$NAMESPACE"
[[ -f "$STORE/d02-test/PUBLISHED" ]]
printf 'D02 synthetic release-publishing tests passed\n'
