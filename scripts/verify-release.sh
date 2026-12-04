#!/usr/bin/env bash
# Verify a release. Signed mode is explicit; legacy digest-only mode never
# silently falls back after signature, schema, or identity verification fails.
set -euo pipefail
umask 077
export LC_ALL=C

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<'EOF'
Usage:
  verify-release.sh --bundle DIR --schema 1 --signed
      --trust-anchor FILE --trust-anchor-sha256 SHA256 --identity NAME
      [--namespace insta-nix-release] [--manifest-digest SHA256]
      [--expected-sha COMMIT] [--expected-tag TAG]
      [--expected-profile PROFILE] [--expected-architecture ARCH]
      [--expected-inventory FILE]
  verify-release.sh --bundle DIR --schema 1 --legacy-digest-only
      --manifest-digest SHA256 [--expected-sha COMMIT]
      [--expected-profile PROFILE] [--expected-architecture ARCH]

Signed mode requires SHA256SUMS.sig + release.json.sig, release.json,
authenticated SHA256SUMS, strict checksums, six-line release, versioned
inventory, passed validation for the same commit/profile/architecture,
inventory identity, exact manifest digest, artifact size, and an EXTERNAL
trust anchor pinned by SHA256. A key inside the bundle is never trusted.
Legacy digest-only mode is explicit and supports old three-entry SHA256SUMS.
EOF
}

bundle=""
schema=1
mode=""
trust_anchor=""
trust_anchor_sha256=""
identity=""
namespace="insta-nix-release"
manifest_digest=""
expected_sha=""
expected_tag=""
expected_profile=""
expected_architecture="x86_64-linux"
expected_inventory=""

while (( $# > 0 )); do
  case "$1" in
    --bundle) [[ $# -ge 2 ]] || die '--bundle requires a path'; bundle="$2"; shift 2 ;;
    --schema) [[ $# -ge 2 ]] || die '--schema requires a value'; schema="$2"; shift 2 ;;
    --signed) mode=signed; shift ;;
    --legacy-digest-only) mode=legacy; shift ;;
    --trust-anchor) [[ $# -ge 2 ]] || die '--trust-anchor requires a path'; trust_anchor="$2"; shift 2 ;;
    --trust-anchor-sha256) [[ $# -ge 2 ]] || die '--trust-anchor-sha256 requires SHA256'; trust_anchor_sha256="$2"; shift 2 ;;
    --identity) [[ $# -ge 2 ]] || die '--identity requires a name'; identity="$2"; shift 2 ;;
    --namespace) [[ $# -ge 2 ]] || die '--namespace requires a name'; namespace="$2"; shift 2 ;;
    --manifest-digest) [[ $# -ge 2 ]] || die '--manifest-digest requires SHA256'; manifest_digest="$2"; shift 2 ;;
    --expected-sha) [[ $# -ge 2 ]] || die '--expected-sha requires COMMIT'; expected_sha="$2"; shift 2 ;;
    --expected-tag) [[ $# -ge 2 ]] || die '--expected-tag requires TAG'; expected_tag="$2"; shift 2 ;;
    --expected-profile) [[ $# -ge 2 ]] || die '--expected-profile requires PROFILE'; expected_profile="$2"; shift 2 ;;
    --expected-architecture) [[ $# -ge 2 ]] || die '--expected-architecture requires ARCH'; expected_architecture="$2"; shift 2 ;;
    --expected-inventory) [[ $# -ge 2 ]] || die '--expected-inventory requires FILE'; expected_inventory="$2"; shift 2 ;;
    --help|-h) usage; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done

[[ -n "$bundle" ]] || { usage >&2; die '--bundle is required'; }
[[ "$schema" == 1 ]] || die 'unsupported schema; schema 1 required'
[[ "$mode" == signed || "$mode" == legacy ]] || die 'choose explicitly --signed or --legacy-digest-only'
for tool in realpath sha256sum awk sort find jq ssh-keygen stat grep; do
  command -v "$tool" >/dev/null 2>&1 || die "required utility unavailable: $tool"
done

bundle="$(realpath -e -- "$bundle" 2>/dev/null)" || die 'release directory unavailable'
[[ -d "$bundle" ]] || die 'release directory unavailable'
[[ -f "$bundle/SHA256SUMS" ]] || die 'SHA256SUMS is missing'
[[ -f "$bundle/release" ]] || die 'release is missing'
[[ -n "$manifest_digest" ]] || die 'external manifest digest is required'
[[ "$manifest_digest" =~ ^[0-9a-f]{64}$ ]] || die 'invalid manifest digest'
manifest_size="$(stat -c %s -- "$bundle/SHA256SUMS")" || die 'cannot inspect manifest'
[[ "$manifest_size" =~ ^[0-9]+$ ]] && (( manifest_size <= 65536 )) || die 'manifest is too large'
manifest="$(cat -- "$bundle/SHA256SUMS" && printf '\001')" || die 'cannot read manifest'
manifest="${manifest%$'\001'}"
actual_manifest_digest="$(printf '%s' "$manifest" | sha256sum | awk '{print $1}')"
[[ "$actual_manifest_digest" == "$manifest_digest" ]] || die 'manifest digest mismatch'

declare -A manifest_entries=()
while IFS= read -r line || [[ -n "$line" ]]; do
  [[ "$line" =~ ^[0-9a-f]{64}\ \ (closure[.]nar|source[.]bundle|release|inventory[.]json)$ ]] ||
    die 'manifest contains an invalid entry'
  name="${line:66}"
  [[ -z "${manifest_entries[$name]:-}" ]] || die 'manifest contains duplicate entries'
  manifest_entries[$name]="${line:0:64}"
done < <(printf '%s' "$manifest")
for name in closure.nar source.bundle release; do
  [[ -n "${manifest_entries[$name]:-}" ]] || die "manifest is missing $name"
done
if [[ "$mode" == signed ]]; then
  [[ -n "${manifest_entries[inventory.json]:-}" ]] || die 'manifest is missing inventory.json'
fi

if find "$bundle" -type l -print -quit | grep -q .; then
  die 'symlinks in release bundle are not accepted'
fi

# Strict manifest verification. No extra/missing listed files are accepted.
(cd "$bundle" && printf '%s' "$manifest" | sha256sum --check --strict -) || die 'artifact checksum mismatch'
[[ "$(stat -c %s -- "$bundle/release")" -le 65536 ]] || die 'release metadata is too large'
release_text="$(cat -- "$bundle/release" && printf '\001')" || die 'cannot read release metadata'
release_text="${release_text%$'\001'}"
[[ "$(printf '%s' "$release_text" | sha256sum | awk '{print $1}')" == "${manifest_entries[release]}" ]] ||
  die 'release metadata changed during verification'
mapfile -t release_lines < <(printf '%s' "$release_text")
[[ "${#release_lines[@]}" -eq 6 ]] || die 'release must contain six lines'
revision="${release_lines[0]}"
host="${release_lines[1]}"
system="${release_lines[2]}"
root_binding="${release_lines[3]}"
esp_binding="${release_lines[4]}"
vault_binding="${release_lines[5]}"
[[ "$revision" =~ ^[0-9a-f]{40}$ ]] || die 'invalid release commit'
[[ -n "$host" && "$host" != */* ]] || die 'invalid release host profile'
[[ "$system" =~ ^/nix/store/[a-z0-9]{32}-nixos-system-[^[:space:]/]+$ ]] || die 'invalid system store path'
[[ -n "$root_binding" && -n "$esp_binding" && -n "$vault_binding" ]] || die 'invalid hardware bindings'
[[ -n "$expected_sha" && "$revision" != "$expected_sha" ]] && die 'release commit does not match expected SHA'
[[ -n "$expected_profile" && "$host" != "$expected_profile" ]] && die 'release profile does not match'
[[ "$expected_architecture" == x86_64-linux ]] || die 'unsupported expected architecture'

if [[ "$mode" == legacy ]]; then
  # Explicit legacy mode: no claim of authentication beyond external SHA256.
  exit 0
fi

# Signed mode never downgrades to legacy mode.
[[ -f "$bundle/SHA256SUMS.sig" ]] || die 'SHA256SUMS.sig is missing; no fallback to legacy mode'
[[ -f "$bundle/release.json" ]] || die 'release.json is missing'
[[ -f "$bundle/release.json.sig" ]] || die 'release.json.sig is missing'
[[ -f "$bundle/inventory.json" ]] || die 'inventory.json is missing'
[[ "$(stat -c %s -- "$bundle/inventory.json")" -le 1048576 ]] || die 'inventory is too large'
inventory_text="$(cat -- "$bundle/inventory.json" && printf '\001')" || die 'cannot read inventory'
inventory_text="${inventory_text%$'\001'}"
[[ "$(printf '%s' "$inventory_text" | sha256sum | awk '{print $1}')" == "${manifest_entries[inventory.json]}" ]] ||
  die 'inventory changed during verification'
[[ -n "$trust_anchor" ]] || die 'external trust anchor is required'
[[ -n "$trust_anchor_sha256" ]] || die 'external trust-anchor SHA256 pin is required'
[[ -n "$identity" ]] || die 'signature identity is required'
[[ "$trust_anchor_sha256" =~ ^[0-9a-f]{64}$ ]] || die 'invalid trust-anchor SHA256'
trust_anchor="$(realpath -e -- "$trust_anchor" 2>/dev/null)" || die 'trust anchor unavailable'
[[ -f "$trust_anchor" ]] || die 'trust anchor is not a file'
# Never accept a key shipped inside the untrusted bundle.
[[ "$trust_anchor" != "$bundle" && "$trust_anchor" != "$bundle/"* ]] || die 'trust anchor must be outside the release bundle'
[[ "$(stat -c %s -- "$trust_anchor")" -le 1048576 ]] || die 'trust anchor is too large'
trusted_signers="$(cat -- "$trust_anchor" && printf '\001')" || die 'cannot read trust anchor'
trusted_signers="${trusted_signers%$'\001'}"
[[ "$(printf '%s' "$trusted_signers" | sha256sum | awk '{print $1}')" == "$trust_anchor_sha256" ]] || die 'trust anchor fingerprint mismatch'
[[ "$(stat -c %s -- "$bundle/release.json")" -le 4194304 ]] || die 'release.json is too large'
signed_metadata="$(cat -- "$bundle/release.json" && printf '\001')" || die 'cannot read release.json'
signed_metadata="${signed_metadata%$'\001'}"
printf '%s' "$manifest" | ssh-keygen -Y verify -f <(printf '%s' "$trusted_signers") -I "$identity" -n "$namespace" -s "$bundle/SHA256SUMS.sig" >/dev/null || die 'SHA256SUMS signature verification failed'
printf '%s' "$signed_metadata" | ssh-keygen -Y verify -f <(printf '%s' "$trusted_signers") -I "$identity" -n "$namespace" -s "$bundle/release.json.sig" >/dev/null || die 'release.json signature verification failed'

jq -e '.schema == 1' <<< "$signed_metadata" >/dev/null || die 'release.json schema must be 1'
jq -e '(.sourceRevision | type == "string") and (.commit | type == "string") and
      (.hostProfile | type == "string") and (.profile | type == "string") and
      (.architecture | type == "string") and (.systemStorePath | type == "string") and
      (.inventoryBinding | type == "object") and (.manifestDigest | type == "string") and
      (.validationReport | type == "object") and (.artifactSize | type == "number")' <<< "$signed_metadata" >/dev/null ||
  die 'release.json is missing required fields'

release_commit="$(jq -er '.commit' <<< "$signed_metadata")"
release_source_revision="$(jq -er '.sourceRevision' <<< "$signed_metadata")"
release_profile="$(jq -er '.profile' <<< "$signed_metadata")"
release_host_profile="$(jq -er '.hostProfile' <<< "$signed_metadata")"
release_architecture="$(jq -er '.architecture' <<< "$signed_metadata")"
release_system="$(jq -er '.systemStorePath' <<< "$signed_metadata")"
release_manifest_digest="$(jq -er '.manifestDigest' <<< "$signed_metadata")"
[[ "$release_commit" == "$revision" && "$release_source_revision" == "$revision" ]] || die 'release.json commit does not match release'
[[ "$release_profile" == "$host" && "$release_host_profile" == "$host" ]] || die 'release.json profile does not match release'
[[ "$release_system" == "$system" ]] || die 'release.json system path does not match release'
[[ "$release_manifest_digest" == "$actual_manifest_digest" ]] || die 'release.json manifest digest mismatch'
[[ "$release_architecture" == x86_64-linux && "$release_architecture" == "$expected_architecture" ]] || die 'architecture mismatch'
[[ -n "$expected_sha" && "$release_commit" != "$expected_sha" ]] && die 'release.json commit does not match expected SHA'
[[ -n "$expected_profile" && "$release_profile" != "$expected_profile" ]] && die 'release.json profile does not match'
[[ -n "$expected_tag" ]] && [[ "$(jq -er '.tag' <<< "$signed_metadata")" != "$expected_tag" ]] && die 'tag mismatch'

# Inventory binding must match six-line release and actual inventory sidecar.
[[ "$root_binding" == "/dev/disk/by-uuid/$(jq -er '.inventory.rootFsUuid' <<< "$inventory_text")" ]] || die 'root binding does not match inventory'
[[ "$esp_binding" == "/dev/disk/by-uuid/$(jq -er '.inventory.espFatVolumeUuid' <<< "$inventory_text")" ]] || die 'ESP binding does not match inventory'
[[ "$vault_binding" == "/dev/disk/by-uuid/$(jq -er '.inventory.vaultFsUuid' <<< "$inventory_text")" ]] || die 'Vault binding does not match inventory'
[[ "$(jq -c '.identity' <<< "$inventory_text")" == "$(jq -c '.inventoryBinding' <<< "$signed_metadata")" ]] || die 'inventory binding mismatch'
inventory_profile="$(jq -er '.inventory.profile' <<< "$inventory_text")"
inventory_host="$(jq -er '.inventory.hostId' <<< "$inventory_text")"
if [[ "$inventory_profile" != "$host" ]]; then
  # laptop-base and laptop intentionally share the same laptop-owned physical
  # inventory. This explicit pairing does not allow arbitrary cross-host use.
  [[ "$host" == laptop-base && "$inventory_profile" == laptop && "$inventory_host" == laptop ]] ||
    die 'inventory profile mismatch'
fi
[[ "$(jq -er '.inventory.architecture' <<< "$inventory_text")" == x86_64-linux ]] || die 'inventory architecture mismatch'
if [[ -n "$expected_inventory" ]]; then
  [[ -f "$expected_inventory" ]] || die 'expected inventory unavailable'
  [[ "$(jq -c '.identity' <<< "$inventory_text")" == "$(jq -c '.' "$expected_inventory")" ]] || die 'expected inventory mismatch'
fi

# Required checks match the release gate and D04's report contract. Check the
# signed report itself and require the separately shipped report to match it.
required_checks='["static-validation","build-laptop-base","build-laptop","vm-storage","vm-e2e","vm-orchestration-storage","vm-orchestration-system-first","vm-orchestration-vault-first","runtime-smoke","tool-paths","runtime-loading","python-pip","uv-version","npm-version","node-version","node-execute","native-extension","rustc-version","cargo-version","rust-compile","rust-execute","cxx-compile","cxx-execute","restic-init","restic-backup","restic-check","restic-snapshot-id","restic-restore","restic-byte-compare"]'
jq -e --arg revision "$revision" --argjson required "$required_checks" '
  .validationReport as $r |
  $r.schema == 1 and $r.overall == "pass" and $r.commit == $revision and
  $r.architecture == "x86_64-linux" and
  ($r.profiles | type == "array" and index("laptop") != null and index("laptop-base") != null) and
  ($r.checks | type == "array" and all(.[]; type == "object" and (.id | type == "string")) and
    (map(.id) | length == (unique | length)) and
    all(.[]; .required != true or .status == "pass") and
    ([.[] | select(.required == true and .status == "pass") | .id] as $passed |
      all($required[]; . as $id | $passed | index($id) != null)))
' <<< "$signed_metadata" >/dev/null || die 'validation evidence is incomplete or failed'
jq -e --slurpfile signed <(printf '%s\n' "$signed_metadata") '. == $signed[0].validationReport' \
  "$bundle/validation-report.json" >/dev/null || die 'validation report differs from signed evidence'

# Recompute total artifact size; release.json is not part of signed artifact size.
artifact_size=0
for artifact in closure.nar source.bundle release inventory.json; do
  [[ -f "$bundle/$artifact" ]] || die "missing artifact: $artifact"
  artifact_size=$((artifact_size + $(stat -c %s "$bundle/$artifact")))
done
[[ "$(jq -er '.artifactSize' <<< "$signed_metadata")" == "$artifact_size" ]] || die 'artifact size mismatch'

printf 'Verified release %s profile=%s schema=1 manifest=%s\n' "$revision" "$host" "$actual_manifest_digest"
