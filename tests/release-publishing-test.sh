#!/usr/bin/env bash
# Synthetic D02 tests. No production upload, no real key, no tag, no commit.
set -euo pipefail
umask 077

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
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
SYSTEM=/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-nixos-system-test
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
cat > "$BUNDLE/validation-report.json" <<EOF
{"schema":1,"commit":"$COMMIT","profile":"laptop","architecture":"x86_64-linux","overall":"pass","checks":[{"id":"synthetic","required":true,"status":"pass"}]}
EOF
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


VERIFY=("$REPO_ROOT/scripts/verify-release.sh" --bundle "$BUNDLE" --schema 1 --signed
  --trust-anchor "$ALLOWED" --trust-anchor-sha256 "$TRUST_SHA" --identity "$IDENTITY"
  --namespace "$NAMESPACE" --manifest-digest "$MANIFEST_SHA" --expected-sha "$COMMIT"
  --expected-tag release-stable-test --expected-profile laptop --expected-architecture x86_64-linux)
"${VERIFY[@]}"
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
"$REPO_ROOT/scripts/verify-release.sh" --bundle "$LEGACY" --schema 1 --legacy-digest-only \
  --manifest-digest "$LEGACY_SHA" --expected-sha "$COMMIT" --expected-profile laptop --expected-architecture x86_64-linux
notok no-fallback "${VERIFY[@]/"$TRUST_SHA"/0000000000000000000000000000000000000000000000000000000000000000}"

# Atomic local publication, complete verification, marker, duplicate/repeated refusal.
PUBLISH=("$REPO_ROOT/scripts/publish-release.sh" --bundle "$BUNDLE" --store "$STORE" --release-id d02-test
  --schema 1 --signed --approve-publish --trust-anchor "$ALLOWED" --trust-anchor-sha256 "$TRUST_SHA"
  --identity "$IDENTITY" --namespace "$NAMESPACE" --expected-sha "$COMMIT" --expected-tag release-stable-test
  --expected-profile laptop --expected-architecture x86_64-linux)
"${PUBLISH[@]}" --dry-run
"${PUBLISH[@]}"
[[ -f "$STORE/d02-test/PUBLISHED" ]]
[[ -f "$STORE/d02-test/SHA256SUMS.sig" && -f "$STORE/d02-test/release.json.sig" ]]
notok duplicate-release "${PUBLISH[@]}"
notok repeated-publishing "${PUBLISH[@]}"
[[ -f "$STORE/d02-test/PUBLISHED" ]]
# Incomplete temporary publication cannot be overwritten.
mkdir "$STORE/.tmp-incomplete.XXXX"
notok incomplete-upload "$REPO_ROOT/scripts/publish-release.sh" --bundle "$BUNDLE" --store "$STORE" --release-id incomplete \
  --schema 1 --signed --approve-publish --trust-anchor "$ALLOWED" --trust-anchor-sha256 "$TRUST_SHA" \
  --identity "$IDENTITY" --namespace "$NAMESPACE" --expected-sha "$COMMIT" --expected-tag release-stable-test \
  --expected-profile laptop --expected-architecture x86_64-linux

# Failed build/no artifact cannot publish; no baseline is removed.
notok failed-build "$REPO_ROOT/scripts/publish-release.sh" --bundle "$WORK/no-such-build" --store "$STORE" --release-id failed-build \
  --schema 1 --signed --approve-publish --trust-anchor "$ALLOWED" --trust-anchor-sha256 "$TRUST_SHA" \
  --identity "$IDENTITY" --namespace "$NAMESPACE"
[[ -f "$STORE/d02-test/PUBLISHED" ]]
printf 'D02 synthetic release-publishing tests passed\n'
