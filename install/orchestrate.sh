#!/usr/bin/env bash
# D04 controller is under development. Each mutating phase requires an explicit command.
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: orchestrate.sh [--plan | --dry-run | --status JOURNAL | --apply | --prepare | --mount | --install | --resume | --verify-boot]

--plan is the default. It prints the required installation phases and performs
no target inspection or mutation. --status reads a versioned journal.
--apply performs verified preflight only. --resume performs safe inspection
and reconciliation and may complete verified missing mounts or retry an
interrupted installation; it never formats or reboots.
--prepare, --mount and --install execute only the explicitly selected phase;
--prepare requires operation-specific approval and the installer's confirmation.
--verify-boot requires --confirm-rebooted OPERATION_UUID and verifies the base
over strict SSH; it never initiates a reboot. Target disk and external staging
must remain locally inspectable. Remote-only controller support is incomplete.
USAGE
}

die() { printf 'error: %s\n' "$*" >&2; exit 2; }
mode="${1:---plan}"
case "$mode" in
  --help|-h)
    [[ $# -eq 1 ]] || die 'unexpected arguments'
    usage
    ;;
  --plan|--dry-run)
    if (( $# > 1 )); then
      shift
      exec python3 "$(dirname -- "${BASH_SOURCE[0]}")/orchestrate.py" plan "$@"
    fi
    cat <<'PLAN'
D04 installation plan (no action taken):
  1. Bind the operation, approved backup, exact release and machine inventory.
  2. Verify the authenticated release, inventory and external staging.
  3. Run the existing unmounted-disk preflight.
  4. Obtain explicit operation-specific destructive approval.
  5. Prepare the approved disk with the existing interactive installer.
  6. Verify partitions, protected Vault and intended mounts.
  7. Install the verified release and check its postconditions.
  8. Obtain approved reboot and strictly verify the expected SSH host.
  9. Verify the booted base system and required services.
  10. Hand off to workstation provisioning; never format on resume.
See docs/automation/INSTALL-ORCHESTRATION.md for the safety contract.
PLAN
    ;;
  --status)
    [[ $# -eq 2 ]] || die '--status requires a journal path'
    exec python3 "$(dirname -- "${BASH_SOURCE[0]}")/orchestration_status.py" "$2"
    ;;
  --apply|--prepare|--mount|--install|--resume|--verify-boot)
    case "$mode" in
      --apply) action=preflight ;;
      --prepare) action=prepare ;;
      --mount) action=mount ;;
      --install) action=install ;;
      --resume) action=resume ;;
      --verify-boot) action=verify-boot ;;
    esac
    shift
    exec python3 "$(dirname -- "${BASH_SOURCE[0]}")/orchestrate.py" "$action" "$@"
    ;;
  *) die "unknown argument: $mode" ;;
esac
