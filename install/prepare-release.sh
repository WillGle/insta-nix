#!/usr/bin/env bash
# Build and export a release on a machine with a persistent Nix store.
set -euo pipefail
umask 077

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

revision="${1:-}"
host="${2:-}"
[[ "$revision" =~ ^[0-9a-f]{40}$ ]] || die 'specify a full Git commit SHA'
[[ "$host" =~ ^[a-zA-Z0-9][a-zA-Z0-9_-]*$ && $# -eq 3 ]] ||
  die 'usage: prepare-release.sh COMMIT HOST OUTPUT_DIRECTORY'

output="$(realpath -m -- "$3")"
repo="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
script_dir="$repo/install"
cd -- "$repo"
[[ "$(git rev-parse HEAD)" == "$revision" ]] ||
  die 'check out the requested revision first'
[[ -z "$(git status --porcelain)" ]] || die 'release requires a clean checkout'
git cat-file -e "$revision:flake.lock" || die 'revision has no flake.lock'
mkdir -- "$output" || die 'release directory must be new'

nix=(nix --extra-experimental-features 'nix-command flakes')
config="git+file://$repo?rev=$revision#nixosConfigurations.$host.config"

# One host-owned immutable inventory is the release hardware contract.  The
# generated hardware.nix remains independent and is not rewritten.
inventory_json="$output/inventory.json"
"${nix[@]}" eval --json --no-update-lock-file --no-write-lock-file "$config" --apply '
  c:
  let
    i = c.instaNix.inventory;
  in
  {
    schemaVersion = 1;
    kind = "insta-nix-inventory-sidecar";
    inventory = i;
    identity = {
      schemaVersion = i.schemaVersion;
      hostId = i.hostId;
      profile = i.profile;
      architecture = i.architecture;
      osWholeDiskById = i.os.wholeDiskById;
      osSerial = i.os.serial;
      rootFsUuid = i.rootFsUuid;
      espFatVolumeUuid = i.espFatVolumeUuid;
      vaultPhysicalById = i.vault.physicalById;
      vaultSerial = i.vault.serial;
      vaultFsUuid = i.vaultFsUuid;
    };
  }
' > "$inventory_json"
bash "$script_dir/inventory.sh" verify-sidecar "$inventory_json"

# Fail if output staging is not physically separate from the OS target or is
# anywhere under /mnt.  Unknown backing storage is not accepted.
inventory_target="$(command -v jq >/dev/null 2>&1 && jq -er '.identity.osWholeDiskById' "$inventory_json" || true)"
[[ -n "$inventory_target" ]] || die 'cannot determine inventory OS target'
bash "$script_dir/inventory.sh" check-staging "$inventory_json" "$output" "$inventory_target"

# shellcheck disable=SC2016
ssh="$("${nix[@]}" eval --json --no-update-lock-file --no-write-lock-file "$config" --apply '
  c: c.services.openssh.enable
    && c.users.users.${c.primaryUser.username}.openssh.authorizedKeys.keys != []
')"
[[ "$ssh" == true ]] || die 'enable SSH and declare an authorized public key for the primary user'

system="$("${nix[@]}" build --print-out-paths --no-update-lock-file --no-write-lock-file \
  --out-link "$output/.build-root" "$config.system.build.toplevel")"
[[ "$system" =~ ^/nix/store/[a-z0-9]{32}-nixos-system-[^[:space:]/]+$ ]] ||
  die 'unexpected system store path'
closure="$(nix-store --query --requisites "$system")"
mapfile -t paths <<< "$closure"
nix-store --export "${paths[@]}" > "$output/closure.nar"
unlink "$output/.build-root"
git bundle create "$output/source.bundle" HEAD
[[ "$(git bundle list-heads "$output/source.bundle" HEAD)" == "$revision HEAD" ]] ||
  die "checkout changed during release preparation"

# Six-line release contract remains exactly revision, host, system, root, ESP,
# Vault.  No private key or extra metadata is added to this file.
root_binding="$(jq -er '.inventory.rootFs.device' "$inventory_json")"
esp_binding="$(jq -er '.inventory.esp.device' "$inventory_json")"
vault_binding="$(jq -er '.inventory.vault.device' "$inventory_json")"
printf '%s\n' "$revision" "$host" "$system" "$root_binding" "$esp_binding" "$vault_binding" > "$output/release"
(
  cd -- "$output"
  sha256sum closure.nar source.bundle release inventory.json > .SHA256SUMS.new
  mv -- .SHA256SUMS.new SHA256SUMS
  sha256sum SHA256SUMS
)

# D02 versioned release metadata. It is not listed inside SHA256SUMS because it
# records SHA256SUMS' digest; release.json.sig independently authenticates it.
manifest_digest="$(sha256sum "$output/SHA256SUMS" | awk '{print $1}')"
[[ "$manifest_digest" =~ ^[0-9a-f]{64}$ ]] || die 'cannot compute release manifest digest'
command -v jq >/dev/null 2>&1 || die 'jq is required'
command -v ssh-keygen >/dev/null 2>&1 || die 'ssh-keygen is required'

validation_report="$output/validation-report.json"
if [[ -n "${INSTA_NIX_VALIDATION_REPORT:-}" ]]; then
  [[ -f "${INSTA_NIX_VALIDATION_REPORT}" ]] || die 'validation report is unavailable'
  cp -- "${INSTA_NIX_VALIDATION_REPORT}" "$validation_report"
else
  jq -n --arg commit "$revision" \
    '{schema:1, commit:$commit, overall:"not-run", checks:[]}' > "$validation_report"
fi
validation_report_json="$(cat -- "$validation_report")"
if [[ -n "${INSTA_NIX_VALIDATION_REPORT:-}" ]]; then
  jq -e --arg host "$host" '
    .schema == 1 and .commit == "'"$revision"'" and .overall == "pass" and
    .architecture == "x86_64-linux" and
    ((.profile == $host) or (.profiles | type == "array" and index($host) != null)) and
    ([.checks[]? | select(.required == true and .status != "pass")] | length == 0)
  ' <<< "$validation_report_json" >/dev/null || die 'invalid validation report'
else
  jq -e '.schema == 1 and .commit != "" and .overall == "not-run"' <<< "$validation_report_json" >/dev/null ||
    die 'invalid validation report'
fi

artifact_size=0
for artifact in closure.nar source.bundle release inventory.json; do
  artifact_size=$((artifact_size + $(stat -c %s "$output/$artifact")))
done
release_tag="${INSTA_NIX_RELEASE_TAG:-}"
architecture="$(jq -er '.identity.architecture' "$inventory_json")"
inventory_binding="$(jq -c '.identity' "$inventory_json")"
system_store_path="$system"

jq -n \
  --arg schema "1" \
  --arg sourceRevision "$revision" \
  --arg commit "$revision" \
  --arg tag "$release_tag" \
  --arg hostProfile "$host" \
  --arg profile "$host" \
  --arg architecture "$architecture" \
  --arg systemStorePath "$system_store_path" \
  --argjson inventoryBinding "$inventory_binding" \
  --arg manifestDigest "$manifest_digest" \
  --argjson validationReport "$validation_report_json" \
  --argjson artifactSize "$artifact_size" \
  '{
    schema: ($schema|tonumber),
    sourceRevision: $sourceRevision,
    commit: $commit,
    tag: $tag,
    hostProfile: $hostProfile,
    profile: $profile,
    architecture: $architecture,
    systemStorePath: $systemStorePath,
    inventoryBinding: $inventoryBinding,
    manifestDigest: $manifestDigest,
    validationReport: $validationReport,
    artifactSize: $artifactSize,
    sourceBundle: "source.bundle",
    release: "release",
    inventory: "inventory.json",
    manifest: "SHA256SUMS"
  }' > "$output/release.json"

# Optional production signing key is supplied by the owner-enrolled isolated
# release environment. It is never copied into output or printed.
if [[ -n "${INSTA_NIX_RELEASE_SIGNING_KEY:-}" ]]; then
  [[ -f "${INSTA_NIX_RELEASE_SIGNING_KEY}" ]] || die 'release signing key is unavailable'
  ssh-keygen -Y sign -f "${INSTA_NIX_RELEASE_SIGNING_KEY}" -n insta-nix-release \
    "$output/SHA256SUMS" >/dev/null
  ssh-keygen -Y sign -f "${INSTA_NIX_RELEASE_SIGNING_KEY}" -n insta-nix-release \
    "$output/release.json" >/dev/null
fi
