#!/usr/bin/env bash
# Publish a verified signed release to an owner-approved local artifact store.
# Atomic directory rename + completion marker; baseline artifacts are never
# deleted. Production upload requires owner-approved backend + credentials;
# this implementation's tested backend is a local fixture directory.
set -euo pipefail
umask 077
export LC_ALL=C

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<'EOF'
Usage:
  publish-release.sh --bundle DIR --store DIR --release-id NAME
      --schema 1 --signed --approve-publish
      --trust-anchor FILE --trust-anchor-sha256 SHA256 --identity NAME
      [--namespace insta-nix-release] [--expected-sha COMMIT]
      [--expected-tag TAG] [--expected-profile PROFILE]
      [--expected-architecture x86_64-linux] [--dry-run]

Verify first; then create a NEW immutable store/release-id, check quota,
copy complete artifacts, verify copies, write PUBLISHED last, atomically rename.
No production upload, no credentials in artifacts, no baseline deletion.
EOF
}

bundle=""
store=""
release_id=""
schema=1
approved=false
signed=false
trust_anchor=""
trust_anchor_sha256=""
identity=""
namespace="insta-nix-release"
expected_sha=""
expected_tag=""
expected_profile=""
expected_architecture="x86_64-linux"
dry_run=false

while (( $# > 0 )); do
  case "$1" in
    --bundle) [[ $# -ge 2 ]] || die '--bundle requires a path'; bundle="$2"; shift 2 ;;
    --store) [[ $# -ge 2 ]] || die '--store requires a path'; store="$2"; shift 2 ;;
    --release-id) [[ $# -ge 2 ]] || die '--release-id requires a name'; release_id="$2"; shift 2 ;;
    --schema) [[ $# -ge 2 ]] || die '--schema requires a value'; schema="$2"; shift 2 ;;
    --signed) signed=true; shift ;;
    --approve-publish) approved=true; shift ;;
    --trust-anchor) [[ $# -ge 2 ]] || die '--trust-anchor requires a path'; trust_anchor="$2"; shift 2 ;;
    --trust-anchor-sha256) [[ $# -ge 2 ]] || die '--trust-anchor-sha256 requires SHA256'; trust_anchor_sha256="$2"; shift 2 ;;
    --identity) [[ $# -ge 2 ]] || die '--identity requires a name'; identity="$2"; shift 2 ;;
    --namespace) [[ $# -ge 2 ]] || die '--namespace requires a name'; namespace="$2"; shift 2 ;;
    --expected-sha) [[ $# -ge 2 ]] || die '--expected-sha requires COMMIT'; expected_sha="$2"; shift 2 ;;
    --expected-tag) [[ $# -ge 2 ]] || die '--expected-tag requires TAG'; expected_tag="$2"; shift 2 ;;
    --expected-profile) [[ $# -ge 2 ]] || die '--expected-profile requires PROFILE'; expected_profile="$2"; shift 2 ;;
    --expected-architecture) [[ $# -ge 2 ]] || die '--expected-architecture requires ARCH'; expected_architecture="$2"; shift 2 ;;
    --dry-run) dry_run=true; shift ;;
    --help|-h) usage; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done

[[ -n "$bundle" && -n "$store" && -n "$release_id" ]] || { usage >&2; die '--bundle, --store, --release-id are required'; }
[[ "$schema" == 1 ]] || die 'schema 1 required'
[[ "$signed" == true ]] || die 'publishing requires signed mode; no legacy fallback'
[[ "$approved" == true ]] || die 'publishing requires explicit --approve-publish'
[[ "$release_id" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ && "$release_id" != .* && "$release_id" != *..* ]] || die 'invalid release-id'
[[ "$expected_architecture" == x86_64-linux ]] || die 'unsupported architecture'
for tool in realpath sha256sum awk find sort cp mv mktemp df du flock jq ssh-keygen stat grep; do
  command -v "$tool" >/dev/null 2>&1 || die "required utility unavailable: $tool"
done

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
verify_args=(
  --bundle "$bundle" --schema 1 --signed
  --trust-anchor "$trust_anchor" --trust-anchor-sha256 "$trust_anchor_sha256"
  --identity "$identity" --namespace "$namespace"
  --expected-architecture "$expected_architecture"
)
[[ -n "$expected_sha" ]] && verify_args+=(--expected-sha "$expected_sha")
[[ -n "$expected_tag" ]] && verify_args+=(--expected-tag "$expected_tag")
[[ -n "$expected_profile" ]] && verify_args+=(--expected-profile "$expected_profile")
manifest_digest="$(sha256sum "$bundle/SHA256SUMS" | awk '{print $1}')"
verify_args+=(--manifest-digest "$manifest_digest")
bash "$script_dir/verify-release.sh" "${verify_args[@]}"

bundle="$(realpath -e -- "$bundle")"
store="$(realpath -m -- "$store")"
[[ -d "$store" || ! -e "$store" ]] || die 'artifact store is not a directory'
# Do not publish credentials/private keys or secret-bearing files.
if find "$bundle" \( -iname '*.key' -o -iname '*.pem' -o -iname '*.agekey' -o -iname 'id_rsa' -o -iname 'id_ed25519' -o -iname '.env' -o -iname '*.secret' \) -print -quit | grep -q .; then
  die 'release contains secret-like filenames'
fi
if grep -R -I -l -E 'BEGIN (OPENSSH|RSA|EC|PRIVATE) PRIVATE KEY|RESTIC_PASSWORD|AGE-SECRET-KEY' "$bundle" 2>/dev/null | grep -q .; then
  die 'release contains secret-like material'
fi

artifact_size="$(du -sb "$bundle" | awk '{print $1}')"
[[ "$artifact_size" =~ ^[0-9]+$ ]] || die 'cannot determine artifact size'
if [[ "$dry_run" == true ]]; then
  printf 'Dry-run verified release %s; artifact bytes=%s; no publication\n' "$release_id" "$artifact_size"
  exit 0
fi

mkdir -p -- "$store"
store="$(realpath -e -- "$store")"
# Reject publishing inside the untrusted bundle.
[[ "$store" != "$bundle" && "$store" != "$bundle/"* ]] || die 'artifact store must be separate from bundle'
# Quota check: require artifact size plus 10% headroom before copying.
required=$((artifact_size + artifact_size / 10 + 1))
available_kb="$(df -Pk "$store" | awk 'NR==2 {print $4}')"
[[ "$available_kb" =~ ^[0-9]+$ ]] || die 'cannot inspect artifact store quota'
available=$((available_kb * 1024))
(( available > required )) || die 'artifact store quota is insufficient'
[[ -w "$store" ]] || die 'artifact store is not writable'

exec 9>"$store/.publish.lock"
flock -n 9 || die 'another publish operation is running'
# Recheck destination under lock; duplicate/incomplete releases fail closed.
[[ ! -e "$store/$release_id" ]] || die 'duplicate release or incomplete prior publication exists; nothing was deleted'
if find "$store" -maxdepth 1 -name ".tmp-$release_id.*" -print -quit | grep -q .; then
  die 'incomplete temporary publication exists; refusing to overwrite'
fi

tmp="$(mktemp -d "$store/.tmp-$release_id.XXXXXX")"
cleanup() { if [[ -n "${tmp:-}" && -d "$tmp" ]]; then find "$tmp" -depth -delete 2>/dev/null || true; fi; }
trap cleanup EXIT
cp -a -- "$bundle/." "$tmp/"
# Re-verify exact copied artifact set before completion.
manifest_digest_copy="$(sha256sum "$tmp/SHA256SUMS" | awk '{print $1}')"
[[ "$manifest_digest_copy" == "$manifest_digest" ]] || die 'copied manifest changed'
(cd "$tmp" && sha256sum --check --strict SHA256SUMS) || die 'copied artifact verification failed'
[[ -f "$tmp/SHA256SUMS.sig" && -f "$tmp/release.json" && -f "$tmp/release.json.sig" ]] || die 'incomplete signed artifact upload'
# Revalidate the copied signed metadata and external report, not only the
# checksum-listed artifacts: the source directory may have changed after the
# first verification. The external trust anchor and original digest stay pinned.
copy_verify_args=(--bundle "$tmp" --schema 1 --signed
  --trust-anchor "$trust_anchor" --trust-anchor-sha256 "$trust_anchor_sha256"
  --identity "$identity" --namespace "$namespace"
  --expected-architecture "$expected_architecture" --manifest-digest "$manifest_digest")
[[ -n "$expected_sha" ]] && copy_verify_args+=(--expected-sha "$expected_sha")
[[ -n "$expected_tag" ]] && copy_verify_args+=(--expected-tag "$expected_tag")
[[ -n "$expected_profile" ]] && copy_verify_args+=(--expected-profile "$expected_profile")
bash "$script_dir/verify-release.sh" "${copy_verify_args[@]}"
if find "$tmp" \( -iname '*.key' -o -iname '*.pem' -o -iname '*.agekey' -o -iname 'id_rsa' -o -iname 'id_ed25519' -o -iname '.env' -o -iname '*.secret' \) -print -quit | grep -q .; then
  die 'copied release contains secret-like filenames'
fi
if grep -R -I -l -E 'BEGIN (OPENSSH|RSA|EC|PRIVATE) PRIVATE KEY|RESTIC_PASSWORD|AGE-SECRET-KEY' "$tmp" 2>/dev/null | grep -q .; then
  die 'copied release contains secret-like material'
fi
# Marker is last; atomic rename follows only after all verification.
printf 'schema=1\nrelease_id=%s\nmanifest_sha256=%s\n' "$release_id" "$manifest_digest" > "$tmp/PUBLISHED"
# Rename while holding lock; do not remove any previous baseline.
mv -T -- "$tmp" "$store/$release_id"
tmp=""
trap - EXIT
printf 'Published %s at %s; manifest_sha256=%s; artifact_size=%s\n' "$release_id" "$store/$release_id" "$manifest_digest" "$artifact_size"
