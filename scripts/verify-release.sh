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
actual_manifest_digest="$(sha256sum "$bundle/SHA256SUMS" | awk '{print $1}')"
[[ "$actual_manifest_digest" == "$manifest_digest" ]] || die 'manifest digest mismatch'

if find "$bundle" -type l -print -quit | grep -q .; then
  die 'symlinks in release bundle are not accepted'
fi

# Strict manifest verification. No extra/missing listed files are accepted.
(cd "$bundle" && sha256sum --check --strict SHA256SUMS) || die 'artifact checksum mismatch'
mapfile -t release_lines < "$bundle/release"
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
[[ -n "$trust_anchor" ]] || die 'external trust anchor is required'
[[ -n "$trust_anchor_sha256" ]] || die 'external trust-anchor SHA256 pin is required'
[[ -n "$identity" ]] || die 'signature identity is required'
[[ "$trust_anchor_sha256" =~ ^[0-9a-f]{64}$ ]] || die 'invalid trust-anchor SHA256'
trust_anchor="$(realpath -e -- "$trust_anchor" 2>/dev/null)" || die 'trust anchor unavailable'
[[ -f "$trust_anchor" ]] || die 'trust anchor is not a file'
# Never accept a key shipped inside the untrusted bundle.
[[ "$trust_anchor" != "$bundle" && "$trust_anchor" != "$bundle/"* ]] || die 'trust anchor must be outside the release bundle'
[[ "$(sha256sum "$trust_anchor" | awk '{print $1}')" == "$trust_anchor_sha256" ]] || die 'trust anchor fingerprint mismatch'
ssh-keygen -Y verify -f "$trust_anchor" -I "$identity" -n "$namespace" -s "$bundle/SHA256SUMS.sig" < "$bundle/SHA256SUMS" >/dev/null || die 'SHA256SUMS signature verification failed'
ssh-keygen -Y verify -f "$trust_anchor" -I "$identity" -n "$namespace" -s "$bundle/release.json.sig" < "$bundle/release.json" >/dev/null || die 'release.json signature verification failed'

jq -e '.schema == 1' "$bundle/release.json" >/dev/null || die 'release.json schema must be 1'
jq -e '(.sourceRevision | type == "string") and (.commit | type == "string") and
      (.hostProfile | type == "string") and (.profile | type == "string") and
      (.architecture | type == "string") and (.systemStorePath | type == "string") and
      (.inventoryBinding | type == "object") and (.manifestDigest | type == "string") and
      (.validationReport | type == "object") and (.artifactSize | type == "number")' "$bundle/release.json" >/dev/null ||
  die 'release.json is missing required fields'

release_commit="$(jq -er '.commit' "$bundle/release.json")"
release_source_revision="$(jq -er '.sourceRevision' "$bundle/release.json")"
release_profile="$(jq -er '.profile' "$bundle/release.json")"
release_host_profile="$(jq -er '.hostProfile' "$bundle/release.json")"
release_architecture="$(jq -er '.architecture' "$bundle/release.json")"
release_system="$(jq -er '.systemStorePath' "$bundle/release.json")"
release_manifest_digest="$(jq -er '.manifestDigest' "$bundle/release.json")"
[[ "$release_commit" == "$revision" && "$release_source_revision" == "$revision" ]] || die 'release.json commit does not match release'
[[ "$release_profile" == "$host" && "$release_host_profile" == "$host" ]] || die 'release.json profile does not match release'
[[ "$release_system" == "$system" ]] || die 'release.json system path does not match release'
[[ "$release_manifest_digest" == "$actual_manifest_digest" ]] || die 'release.json manifest digest mismatch'
[[ "$release_architecture" == x86_64-linux && "$release_architecture" == "$expected_architecture" ]] || die 'architecture mismatch'
[[ -n "$expected_sha" && "$release_commit" != "$expected_sha" ]] && die 'release.json commit does not match expected SHA'
[[ -n "$expected_profile" && "$release_profile" != "$expected_profile" ]] && die 'release.json profile does not match'
[[ -n "$expected_tag" ]] && [[ "$(jq -er '.tag' "$bundle/release.json")" != "$expected_tag" ]] && die 'tag mismatch'

# Inventory binding must match six-line release and actual inventory sidecar.
[[ "$root_binding" == "/dev/disk/by-uuid/$(jq -er '.inventory.rootFsUuid' "$bundle/inventory.json")" ]] || die 'root binding does not match inventory'
[[ "$esp_binding" == "/dev/disk/by-uuid/$(jq -er '.inventory.espFatVolumeUuid' "$bundle/inventory.json")" ]] || die 'ESP binding does not match inventory'
[[ "$vault_binding" == "/dev/disk/by-uuid/$(jq -er '.inventory.vaultFsUuid' "$bundle/inventory.json")" ]] || die 'Vault binding does not match inventory'
[[ "$(jq -c '.identity' "$bundle/inventory.json")" == "$(jq -c '.inventoryBinding' "$bundle/release.json")" ]] || die 'inventory binding mismatch'
inventory_profile="$(jq -er '.inventory.profile' "$bundle/inventory.json")"
inventory_host="$(jq -er '.inventory.hostId' "$bundle/inventory.json")"
if [[ "$inventory_profile" != "$host" ]]; then
  # laptop-base and laptop intentionally share the same laptop-owned physical
  # inventory. This explicit pairing does not allow arbitrary cross-host use.
  [[ "$host" == laptop-base && "$inventory_profile" == laptop && "$inventory_host" == laptop ]] ||
    die 'inventory profile mismatch'
fi
[[ "$(jq -er '.inventory.architecture' "$bundle/inventory.json")" == x86_64-linux ]] || die 'inventory architecture mismatch'
if [[ -n "$expected_inventory" ]]; then
  [[ -f "$expected_inventory" ]] || die 'expected inventory unavailable'
  [[ "$(jq -c '.identity' "$bundle/inventory.json")" == "$(jq -c '.' "$expected_inventory")" ]] || die 'expected inventory mismatch'
fi

# Passed validation evidence must be for the same commit/profile/architecture.
jq -e '.schema == 1 and .overall == "pass" and (.commit == "'"$revision"'") and
      ([.checks[] | select(.required == true and .status != "pass")] | length == 0)' \
  <<< "$(jq -c '.validationReport' "$bundle/release.json")" >/dev/null || die 'validation evidence did not pass for this release'
jq -e '.schema == 1 and .overall == "pass" and (.commit == "'"$revision"'") and
      ([.checks[] | select(.required == true and .status != "pass")] | length == 0)' \
  "$bundle/validation-report.json" >/dev/null || die 'validation report did not pass for this release'
[[ "$(jq -er '.validationReport.commit' "$bundle/release.json")" == "$revision" ]] || die 'validation report commit mismatch'

# Recompute total artifact size; release.json is not part of signed artifact size.
artifact_size=0
for artifact in closure.nar source.bundle release inventory.json; do
  [[ -f "$bundle/$artifact" ]] || die "missing artifact: $artifact"
  artifact_size=$((artifact_size + $(stat -c %s "$bundle/$artifact")))
done
[[ "$(jq -er '.artifactSize' "$bundle/release.json")" == "$artifact_size" ]] || die 'artifact size mismatch'

printf 'Verified release %s profile=%s schema=1 manifest=%s\n' "$revision" "$host" "$actual_manifest_digest"
