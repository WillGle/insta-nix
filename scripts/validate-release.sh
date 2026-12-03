#!/usr/bin/env bash
# Single release-validation entrypoint.
#
# Runs the static checks, both laptop closures, both VM tests when KVM is
# available, and the runtime/Restic smoke suite from the laptop closure. Writes
# one machine-readable result file and fails when any required check does not
# pass. Hardware-only acceptance remains an explicit optional check.
set -euo pipefail

usage() {
  printf '%s\n' \
    'Usage: validate-release.sh [--results FILE] [--commit SHA] [--inject-failure ID]' \
    '' \
    'Runs the mandatory release gate and writes a JSON result artifact.' \
    '' \
    '  --results FILE       write JSON results (default: release-validation.json)' \
    '  --commit SHA         source commit to record (default: git HEAD or unknown)' \
    '  --inject-failure ID  test-only smoke failure; see scripts/release-smoke.sh' \
    '  --help               show this help'
}

die() {
  printf 'error: %s\n' "$*" >&2
  exit 2
}

results="release-validation.json"
commit=""
commit_explicit=false
inject_failure=""

while (( $# > 0 )); do
  case "$1" in
    --results)
      (( $# >= 2 )) || die '--results requires a path'
      results="$2"
      shift 2
      ;;
    --commit)
      (( $# >= 2 )) || die '--commit requires a SHA'
      commit="$2"
      commit_explicit=true
      shift 2
      ;;
    --inject-failure)
      (( $# >= 2 )) || die '--inject-failure requires an ID'
      inject_failure="$2"
      shift 2
      ;;
    --help | -h)
      usage
      exit 0
      ;;
    *)
      die "unknown argument: $1"
      ;;
  esac
done

case "$inject_failure" in
  "" | restic-byte-compare | cxx-execute | rust-execute | node-execute) ;;
  *) die "unknown failure injection: $inject_failure" ;;
esac

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd -- "$repo_root"

head_commit="$(git rev-parse --verify HEAD 2>/dev/null || printf 'unknown')"
tree_status="$(git status --porcelain --untracked-files=normal 2>/dev/null || printf 'unavailable')"
if [[ "$commit_explicit" == true ]]; then
  [[ "$commit" =~ ^[0-9a-f]{40}$ && "$commit" == "$head_commit" ]] ||
    die '--commit must equal the checked-out full commit SHA'
  [[ -z "$tree_status" ]] || die '--commit requires a clean checkout, including untracked files'
elif [[ -z "$tree_status" && "$head_commit" =~ ^[0-9a-f]{40}$ ]]; then
  commit="$head_commit"
else
  # A useful local validation result is not evidence for the clean HEAD.
  commit="dirty-or-unavailable"
fi

umask 077
work="$(mktemp -d "${TMPDIR:-/tmp}/insta-nix-release.XXXXXX")" ||
  die 'cannot create a temporary work directory'

cleanup() {
  if [[ "$work" == "${TMPDIR:-/tmp}"/insta-nix-release.* ]]; then
    rm -rf -- "$work"
  fi
}
trap cleanup EXIT

log_dir="$work/logs"
mkdir -p -- "$log_dir"
tsv="$work/checks.tsv"
: >"$tsv"
gate_status=0

record() {
  local id="$1" required="$2" status="$3" detail="${4:-}"
  detail="${detail//$'\t'/ }"
  detail="${detail//$'\n'/ }"
  detail="${detail:0:240}"
  printf '%s\t%s\t%s\t%s\n' "$id" "$required" "$status" "$detail" >>"$tsv"
}

run_required() {
  local id="$1"
  shift
  local log="$log_dir/$id.log"
  local rc=0
  if "$@" >"$log" 2>&1; then
    record "$id" true pass 'ok'
  else
    rc=$?
    printf '\n--- %s failed (exit %s) ---\n' "$id" "$rc" >&2
    cat "$log" >&2
    record "$id" true fail "exit $rc"
    gate_status=1
  fi
}

run_required static-validation ./scripts/validate.sh
run_required build-laptop-base nix build --no-link --no-update-lock-file --no-write-lock-file \
  .#nixosConfigurations.laptop-base.config.system.build.toplevel
run_required build-laptop nix build --no-link --no-update-lock-file --no-write-lock-file \
  .#nixosConfigurations.laptop.config.system.build.toplevel

if [[ -c /dev/kvm && -r /dev/kvm && -w /dev/kvm ]]; then
  run_required vm-storage nix build --no-link --no-update-lock-file --no-write-lock-file \
    .#remote-install-storage-test
  run_required vm-e2e nix build --no-link --no-update-lock-file --no-write-lock-file \
    .#remote-install-e2e
  run_required vm-orchestration-storage nix build --no-link --no-update-lock-file --no-write-lock-file \
    .#orchestration-storage-test
  run_required vm-orchestration-system-first nix build --no-link --no-update-lock-file --no-write-lock-file \
    .#orchestration-e2e
  run_required vm-orchestration-vault-first nix build --no-link --no-update-lock-file --no-write-lock-file \
    .#orchestration-e2e-vault-first
else
  record vm-storage true blocked '/dev/kvm is unavailable; VM test was not executed'
  record vm-e2e true blocked '/dev/kvm is unavailable; VM test was not executed'
  record vm-orchestration-storage true blocked '/dev/kvm is unavailable; VM test was not executed'
  record vm-orchestration-system-first true blocked '/dev/kvm is unavailable; VM test was not executed'
  record vm-orchestration-vault-first true blocked '/dev/kvm is unavailable; VM test was not executed'
  gate_status=1
fi

smoke_json="$work/release-smoke.json"
system_log="$log_dir/laptop-closure-path.log"
system=""
if grep -q $'^build-laptop\ttrue\tpass\t' "$tsv" &&
  system="$(nix path-info --no-update-lock-file --no-write-lock-file \
    .#nixosConfigurations.laptop.config.system.build.toplevel 2>"$system_log")" &&
  [[ -n "$system" && -x "$system/sw/bin/python3" ]]; then
  smoke_log="$log_dir/runtime-smoke.log"
  smoke_args=(--results "$smoke_json" --commit "$commit")
  if [[ -n "$inject_failure" ]]; then
    smoke_args+=(--inject-failure "$inject_failure")
  fi
  smoke_rc=0
  PATH="$system/sw/bin:$PATH" ./scripts/release-smoke.sh \
    "${smoke_args[@]}" >"$smoke_log" 2>&1 || smoke_rc=$?
  if (( smoke_rc == 0 )); then
    record runtime-smoke true pass 'exit 0'
  else
    record runtime-smoke true fail "exit $smoke_rc"
    gate_status=1
    printf '\n--- runtime-smoke failed (exit %s) ---\n' "$smoke_rc" >&2
    cat "$smoke_log" >&2
  fi
else
  record runtime-smoke true blocked 'laptop closure path unavailable'
  gate_status=1
  if [[ -s "$system_log" ]]; then
    cat "$system_log" >&2
  fi
  smoke_json=""
fi

if ! command -v python3 >/dev/null 2>&1; then
  printf 'error: python3 is required to aggregate release-validation.json\n' >&2
  exit 1
fi

final_head="$(git rev-parse --verify HEAD 2>/dev/null || printf 'unknown')"
final_status="$(git status --porcelain --untracked-files=normal 2>/dev/null || printf 'unavailable')"
if [[ "$commit_explicit" == true ]] && [[ "$final_head" != "$commit" || -n "$final_status" ]]; then
  record source-provenance true fail 'checkout changed during validation'
  gate_status=1
elif [[ "$commit_explicit" == false ]] && [[ "$final_head" != "$head_commit" || -n "$final_status" ]]; then
  commit="dirty-or-unavailable"
fi

aggregation_rc=0
python3 - "$tsv" "$smoke_json" "$results" "$commit" <<'PY' || aggregation_rc=$?
import datetime
import json
import os
import sys

tsv, smoke_json, out, commit = sys.argv[1:5]
checks = []
with open(tsv, encoding="utf-8") as handle:
    for raw in handle:
        raw = raw.rstrip("\n")
        if not raw:
            continue
        check_id, required, status, detail = raw.split("\t", 3)
        checks.append(
            {
                "id": check_id,
                "required": required == "true",
                "status": status,
                "detail": detail,
            }
        )

if smoke_json and os.path.isfile(smoke_json):
    try:
        with open(smoke_json, encoding="utf-8") as handle:
            smoke = json.load(handle)
        smoke_checks = smoke["checks"]
        if not isinstance(smoke_checks, list):
            raise ValueError("checks is not a list")
        checks.extend(smoke_checks)
    except (OSError, ValueError, KeyError, TypeError, json.JSONDecodeError) as exc:
        checks.append(
            {
                "id": "runtime-smoke-results",
                "required": True,
                "status": "fail",
                "detail": f"cannot read smoke results: {exc}",
            }
        )
else:
    checks.append(
        {
            "id": "runtime-smoke-results",
            "required": True,
            "status": "blocked",
            "detail": "smoke results were not written",
        }
    )

checks.append(
    {
        "id": "hardware-owner-acceptance",
        "required": False,
        "status": "not-run",
        "detail": "optional hardware test requires owner consent",
    }
)

required = [check for check in checks if check.get("required")]
overall = "pass" if required and all(check.get("status") == "pass" for check in required) else "fail"
result = {
    "schema": 1,
    "commit": commit,
    "profile": "laptop",
    "profiles": ["laptop-base", "laptop"],
    "architecture": "x86_64-linux",
    "generated_at": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    "overall": overall,
    "checks": checks,
}
os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)
with open(out, "w", encoding="utf-8") as handle:
    json.dump(result, handle, indent=2)
    handle.write("\n")

print(f"release validation: {overall.upper()}")
for check in checks:
    kind = "required" if check.get("required") else "optional"
    print(f"  {str(check.get('status', 'unknown')).upper():9} {check.get('id', 'unknown')} ({kind})")
print(f"results: {os.path.abspath(out)}")
raise SystemExit(0 if overall == "pass" else 1)
PY

if (( aggregation_rc != 0 )); then
  gate_status=1
fi
exit "$gate_status"
