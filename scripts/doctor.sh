#!/usr/bin/env bash
# Read-only Insta-Nix doctor.
#
# Compares machine facts with the policy recorded in /etc/fstab and reports
# storage, swap, system generation, service, network, SSH, toolchain, backup,
# GPU and SMART health. The script never writes to the system, never uses sudo,
# and redacts host-specific identifiers by default.
#
# Exit status: 0 required checks pass, 1 a required check failed or is unknown,
# 2 invalid command line.
set -uo pipefail
export LC_ALL=C

schema=1
json=0
profile=""
profile_source="auto"

usage() {
  cat <<'EOF'
Usage: doctor.sh [--json] [--profile PROFILE]

Read-only Insta-Nix system doctor. Compares machine facts with the desired
policy in /etc/fstab and reports health without writing to the system.

  --json             emit the versioned JSON report (schema 1)
  --profile PROFILE  laptop, laptop-base, or minimal (default: auto)
  --help             show this help

Exit status: 0 required checks pass, 1 required check failed or unknown,
2 invalid command line.

Environment:
  DOCTOR_ROOT                 fixture root for tests (default: empty)
  DOCTOR_FSTAB                policy file (default: $DOCTOR_ROOT/etc/fstab)
  DOCTOR_PROC_SWAPS           swap table (default: $DOCTOR_ROOT/proc/swaps)
  DOCTOR_PROFILE              profile when --profile is absent
  DOCTOR_MIN_FREE_BYTES       root free-byte threshold (default: 5368709120)
  DOCTOR_MIN_FREE_INODES      root free-inode threshold (default: 10000)
  DOCTOR_BACKUP_MAX_AGE_HOURS backup freshness limit (default: 48)
  DOCTOR_BACKUP_CHECK_MAX_AGE_HOURS integrity-check freshness (default: 192)
  DOCTOR_RESTORE_DRILL_MAX_AGE_HOURS restore-drill freshness (default: 768)
  DOCTOR_INCLUDE_IDENTIFIERS  1 to include hostnames, UUIDs and serials
  DOCTOR_DESIRED_RELEASE      owner-managed desired release JSON
  DOCTOR_CHECKOUT             checkout to compare (default: /etc/nixos)
EOF
}

while (( $# > 0 )); do
  case "$1" in
    --json)
      json=1
      shift
      ;;
    --profile)
      (( $# >= 2 )) || {
        printf 'error: --profile requires a value\n' >&2
        exit 2
      }
      profile="$2"
      profile_source="argument"
      shift 2
      ;;
    --help | -h)
      usage
      exit 0
      ;;
    *)
      printf 'error: unknown argument: %s\n' "$1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

root="${DOCTOR_ROOT:-}"
root="${root%/}"
fstab="${DOCTOR_FSTAB:-$root/etc/fstab}"
proc_swaps="${DOCTOR_PROC_SWAPS:-$root/proc/swaps}"
min_free_bytes="${DOCTOR_MIN_FREE_BYTES:-5368709120}"
min_free_inodes="${DOCTOR_MIN_FREE_INODES:-10000}"
backup_max_age_hours="${DOCTOR_BACKUP_MAX_AGE_HOURS:-48}"
backup_check_max_age_hours="${DOCTOR_BACKUP_CHECK_MAX_AGE_HOURS:-192}"
restore_drill_max_age_hours="${DOCTOR_RESTORE_DRILL_MAX_AGE_HOURS:-768}"
include_identifiers="${DOCTOR_INCLUDE_IDENTIFIERS:-0}"

if [[ -z "$profile" ]]; then
  profile="${DOCTOR_PROFILE:-}"
  if [[ -n "$profile" ]]; then
    profile_source="environment"
  fi
fi

if [[ -z "$profile" ]]; then
  if [[ -e "$root/run/current-system/sw/bin/waybar" || -e "$root/run/current-system/sw/bin/sway" ]]; then
    profile="laptop"
  elif [[ -e "$root/run/current-system/sw/bin/restic" ]]; then
    profile="laptop-base"
  else
    profile="minimal"
  fi
  profile_source="auto"
fi

case "$profile" in
  laptop | laptop-base | minimal) ;;
  *)
    printf 'error: unknown profile: %s\n' "$profile" >&2
    exit 2
    ;;
esac

for value in "$min_free_bytes" "$min_free_inodes" "$backup_max_age_hours" "$backup_check_max_age_hours" "$restore_drill_max_age_hours"; do
  [[ "$value" =~ ^[0-9]+$ ]] || {
    printf 'error: numeric environment value expected, got: %s\n' "$value" >&2
    exit 2
  }
done

now_iso() {
  date -u +%Y-%m-%dT%H:%M:%SZ
}

json_str() {
  local value="${1-}"
  value="${value//\\/\\\\}"
  value="${value//\"/\\\"}"
  value="${value//$'\n'/\\n}"
  value="${value//$'\r'/\\r}"
  value="${value//$'\t'/\\t}"
  printf '"%s"' "$value"
}

redact() {
  if [[ "$include_identifiers" == 1 ]]; then
    printf '%s' "$1"
  else
    printf '[redacted]'
  fi
}

# ---------------------------------------------------------------- result model

check_names=()
check_required=()
check_status=()
check_detail=()
check_ts=()

add_check() {
  local name="$1" required="$2" status="$3" detail="${4:-}"
  check_names+=("$name")
  check_required+=("$required")
  check_status+=("$status")
  check_detail+=("$detail")
  check_ts+=("$(now_iso)")
}

required_for() {
  case "$1:$profile" in
    storage-root:* | storage-esp:* | root-capacity:* | system-paths:* | systemd-system:*)
      return 0
      ;;
    storage-vault:laptop | swap:laptop | swap:laptop-base | ssh:laptop | ssh:laptop-base | toolchain:laptop)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

# ----------------------------------------------------------- desired policy

policy_targets=()
policy_fstypes=()
policy_devices=()
policy_uuids=()
policy_options=()
policy_majmins=()
expected_swap_file=""

if [[ -r "$fstab" ]]; then
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%%#*}"
    [[ -n "${line//[[:space:]]/}" ]] || continue
    read -r device target fstype options _ <<<"$line"
    [[ -n "${device:-}" && -n "${target:-}" ]] || continue

    if [[ "$fstype" == "swap" || "$target" == "none" || "$target" == "swap" ]]; then
      if [[ "$device" == /* ]]; then
        expected_swap_file="$device"
      fi
      continue
    fi

    uuid=""
    case "$device" in
      /dev/disk/by-uuid/*) uuid="${device#/dev/disk/by-uuid/}" ;;
    esac

    majmin=""
    if command -v lsblk >/dev/null 2>&1; then
      candidate="$(lsblk -nro MAJ:MIN -- "$device" 2>/dev/null | head -n1)"
      if [[ "$candidate" =~ ^[0-9]+:[0-9]+$ ]]; then
        majmin="$candidate"
      fi
    fi

    policy_targets+=("$target")
    policy_fstypes+=("$fstype")
    policy_devices+=("$device")
    policy_uuids+=("$uuid")
    policy_options+=("${options:-}")
    policy_majmins+=("$majmin")
  done <"$fstab"
fi

# ------------------------------------------------------------ machine facts

machine_targets=()
machine_majmins=()
machine_uuids=()
machine_fstypes=()
machine_mounted=()

machine_arch="$(uname -m 2>/dev/null || printf 'unknown')"
machine_kernel="$(uname -r 2>/dev/null || printf 'unknown')"
machine_hostname="$(cat "$root/etc/hostname" 2>/dev/null || uname -n 2>/dev/null || printf 'unknown')"
machine_current="$(readlink -f "$root/run/current-system" 2>/dev/null || printf 'missing')"
machine_booted="$(readlink -f "$root/run/booted-system" 2>/dev/null || printf 'missing')"
machine_requested="$(readlink -f "$root/nix/var/nix/profiles/system" 2>/dev/null || printf 'missing')"

# ------------------------------------------------------------ storage checks

storage_status() {
  local name="$1" target="$2" fstype="$3" uuid="$4" majmin="$5"
  local required=1 actual="" actual_maj="" actual_uuid="" actual_fstype=""
  required_for "$name" || required=0

  actual="$(findmnt -nro MAJ:MIN,UUID,FSTYPE --mountpoint "$target" 2>/dev/null)"
  if [[ -z "$actual" ]]; then
    machine_targets+=("$target")
    machine_majmins+=("")
    machine_uuids+=("")
    machine_fstypes+=("")
    machine_mounted+=("false")
    if (( required )); then
      add_check "$name" true fail "$target is not mounted"
    else
      add_check "$name" false warn "$target is not mounted (optional for $profile)"
    fi
    return
  fi

  read -r actual_maj actual_uuid actual_fstype _ <<<"$actual"
  machine_targets+=("$target")
  machine_majmins+=("$actual_maj")
  machine_uuids+=("$actual_uuid")
  machine_fstypes+=("$actual_fstype")
  machine_mounted+=("true")

  if [[ ! "$actual_maj" =~ ^[0-9]+:[0-9]+$ ]]; then
    if (( required )); then
      add_check "$name" true unknown "$target has malformed findmnt output"
    else
      add_check "$name" false unknown "$target has malformed findmnt output"
    fi
    return
  fi

  problems=()
  if [[ -n "$fstype" && "$actual_fstype" != "$fstype" ]]; then
    problems+=("filesystem $actual_fstype != $fstype")
  fi
  if [[ -n "$uuid" && "$actual_uuid" != "$uuid" ]]; then
    problems+=("UUID mismatch")
  fi
  if [[ -n "$majmin" && "$actual_maj" != "$majmin" ]]; then
    problems+=("MAJ:MIN $actual_maj != $majmin")
  fi

  if (( ${#problems[@]} > 0 )); then
    detail="$(printf '%s; ' "${problems[@]}")"
    detail="${detail%; }"
    if (( required )); then
      add_check "$name" true fail "$detail"
    else
      add_check "$name" false warn "$detail (optional for $profile)"
    fi
  else
    add_check "$name" "$([[ $required == 1 ]] && printf true || printf false)" pass \
      "$target mounted; UUID and MAJ:MIN match policy"
  fi
}

if [[ ! -r "$fstab" ]]; then
  for name in storage-root storage-esp storage-vault; do
    if required_for "$name"; then
      add_check "$name" true unknown "policy file $fstab is unavailable"
    else
      add_check "$name" false unknown "policy file $fstab is unavailable"
    fi
  done
else
  for i in "${!policy_targets[@]}"; do
    target="${policy_targets[$i]}"
    case "$target" in
      /) name="storage-root" ;;
      /boot) name="storage-esp" ;;
      /mnt/vault) name="storage-vault" ;;
      *) name="storage-${target//\//-}" ;;
    esac
    storage_status "$name" "$target" "${policy_fstypes[$i]}" \
      "${policy_uuids[$i]}" "${policy_majmins[$i]}"
  done

  for expected in / /boot /mnt/vault; do
    found=0
    for target in "${policy_targets[@]}"; do
      [[ "$target" == "$expected" ]] && found=1
    done
    if (( !found )); then
      case "$expected" in
        /) name="storage-root" ;;
        /boot) name="storage-esp" ;;
        *) name="storage-vault" ;;
      esac
      if required_for "$name"; then
        add_check "$name" true fail "$expected is absent from $fstab"
      else
        add_check "$name" false warn "$expected is absent from $fstab (optional for $profile)"
      fi
    fi
  done
fi

# --------------------------------------------------------- root capacity

free_bytes=""
free_inodes=""
if command -v df >/dev/null 2>&1; then
  free_bytes="$(df -B1 --output=avail -- / 2>/dev/null | tail -n1 | tr -d '[:space:]')"
  free_inodes="$(df --output=iavail -- / 2>/dev/null | tail -n1 | tr -d '[:space:]')"
fi

if [[ ! "$free_bytes" =~ ^[0-9]+$ || ! "$free_inodes" =~ ^[0-9]+$ ]]; then
  add_check root-capacity true unknown "cannot read root free space or inodes"
elif (( free_bytes < min_free_bytes )); then
  add_check root-capacity true fail \
    "root has $free_bytes free bytes; policy minimum is $min_free_bytes"
elif (( free_inodes < min_free_inodes )); then
  add_check root-capacity true fail \
    "root has $free_inodes free inodes; policy minimum is $min_free_inodes"
else
  add_check root-capacity true pass \
    "root free: $free_bytes bytes, $free_inodes inodes"
fi

# ---------------------------------------------------------------- swap

zram_active="no"
swapfile_active="no"
swap_readable=0
if [[ -r "$proc_swaps" ]]; then
  swap_readable=1
  while read -r device type _; do
    [[ "$device" == "Filename" ]] && continue
    case "$device" in
      /dev/zram*) zram_active="yes" ;;
    esac
    if [[ "$type" == "file" ]]; then
      swapfile_active="yes"
    fi
    if [[ -n "$expected_swap_file" && "$device" == "$expected_swap_file" ]]; then
      swapfile_active="yes"
    fi
  done <"$proc_swaps"
fi

swap_detail="zram=$zram_active swapfile=$swapfile_active"
case "$profile" in
  laptop)
    if (( !swap_readable )); then
      add_check swap true unknown "swap table $proc_swaps is unavailable"
    elif [[ "$zram_active" == "yes" && "$swapfile_active" == "yes" ]]; then
      add_check swap true pass "$swap_detail"
    else
      add_check swap true fail "$swap_detail; zram and swapfile are required"
    fi
    ;;
  laptop-base)
    if (( !swap_readable )); then
      add_check swap true unknown "swap table $proc_swaps is unavailable"
    elif [[ "$swapfile_active" == "yes" ]]; then
      add_check swap true pass "$swap_detail"
    else
      add_check swap true fail "$swap_detail; swapfile is required"
    fi
    ;;
  *)
    add_check swap false pass "$swap_detail (swap not required for $profile)"
    ;;
esac

# --------------------------------------------------------- system paths

current_path="$root/run/current-system"
booted_path="$root/run/booted-system"
requested_path="$root/nix/var/nix/profiles/system"
missing_paths=()
for path in "$current_path" "$booted_path" "$requested_path"; do
  [[ -e "$path" ]] || missing_paths+=("$path")
done

if (( ${#missing_paths[@]} > 0 )); then
  add_check system-paths true fail \
    "missing: ${missing_paths[*]}"
else
  current_real="$(readlink -f "$current_path" 2>/dev/null || printf '%s' "$current_path")"
  booted_real="$(readlink -f "$booted_path" 2>/dev/null || printf '%s' "$booted_path")"
  requested_real="$(readlink -f "$requested_path" 2>/dev/null || printf '%s' "$requested_path")"
  if [[ "$current_real" != "$booted_real" ]]; then
    add_check system-paths true warn "current system differs from booted system; reboot pending"
  elif [[ "$current_real" != "$requested_real" ]]; then
    add_check system-paths true warn "requested system differs from current system; activation pending"
  else
    add_check system-paths true pass "current, booted and requested system paths agree"
  fi
fi

# An owner-managed record supplies the expected immutable revision and closure.
# This is a drift comparison, not release signature verification or approval.
desired_release="${DOCTOR_DESIRED_RELEASE:-$root/etc/insta-nix/desired-release.json}"
checkout="${DOCTOR_CHECKOUT:-$root/etc/nixos}"
desired_system=""
desired_revision=""
if [[ ! -f "$desired_release" ]] || ! command -v jq >/dev/null 2>&1; then
  add_check release-drift false unknown "desired release record or jq unavailable"
  add_check checkout-drift false unknown "desired release record or jq unavailable"
elif ! desired_system="$(jq -er 'select(type == "object" and keys == ["revision", "schema", "system"] and .schema == 1 and (.revision | type == "string" and test("^[0-9a-f]{40}$")) and (.system | type == "string" and test("^/nix/store/[a-z0-9]{32}-nixos-system-[^/[:space:]]+$"))) | .system' "$desired_release" 2>/dev/null)" ||
     ! desired_revision="$(jq -er '.revision' "$desired_release" 2>/dev/null)"; then
  add_check release-drift false unknown "desired release record is invalid"
  add_check checkout-drift false unknown "desired release record is invalid"
else
  expected_real="$root$desired_system"
  if (( ${#missing_paths[@]} > 0 )); then
    add_check release-drift false unknown "system paths are unavailable"
  elif [[ "$current_real" != "$expected_real" || "$requested_real" != "$expected_real" ]]; then
    add_check release-drift false fail "active or requested system differs from desired release"
  elif [[ "$booted_real" != "$expected_real" ]]; then
    add_check release-drift false warn "desired release is active; reboot pending"
  else
    add_check release-drift false pass "active, booted and requested systems match desired release"
  fi
  if ! command -v git >/dev/null 2>&1 ||
     ! checkout_revision="$(GIT_OPTIONAL_LOCKS=0 git -C "$checkout" rev-parse --verify HEAD 2>/dev/null)" ||
     ! checkout_changes="$(GIT_OPTIONAL_LOCKS=0 git -C "$checkout" status --porcelain --untracked-files=normal 2>/dev/null)"; then
    add_check checkout-drift false unknown "checkout is unavailable or unreadable"
  elif [[ "$checkout_revision" != "$desired_revision" || -n "$checkout_changes" ]]; then
    add_check checkout-drift false fail "checkout revision differs or checkout has changes"
  else
    add_check checkout-drift false pass "checkout is clean and matches desired revision"
  fi
fi

# Reconciler plans compare manifests without changing packages or state. Each
# scope is inspected only by its owning user; absence remains unknown.
check_reconcile_plan() {
  local name="$1" program="$2" scope="$3" output summary pattern
  if ! command -v "$program" >/dev/null 2>&1 || ! command -v timeout >/dev/null 2>&1; then
    add_check "$name" false unknown "reconciler unavailable"
    return
  fi
  if [[ "$scope" == tools ]]; then
    if ! output="$(timeout 60 "$program" --plan --read-only 2>/dev/null)"; then
      add_check "$name" false unknown "reconciliation plan failed or timed out"
      return
    fi
    pattern='^summary: installed=[0-9]+ missing=[0-9]+ mismatches=[0-9]+$'
  else
    if ! output="$(timeout 60 "$program" --plan --read-only "--$scope" 2>/dev/null)"; then
      add_check "$name" false unknown "reconciliation plan failed or timed out"
      return
    fi
    pattern='^summary: missing=[0-9]+ mismatches=[0-9]+ remote_missing=[0-9]+$'
  fi
  summary="$(printf '%s\n' "$output" | awk '/^summary: / { print; n++ } END { if (n != 1) exit 1 }')" || summary=""
  if [[ ! "$summary" =~ $pattern ]]; then
    add_check "$name" false unknown "reconciliation plan output is invalid"
  elif [[ "$scope" == tools && "$summary" =~ ^summary:\ installed=[0-9]+\ missing=0\ mismatches=0$ ]] ||
       [[ "$scope" != tools && "$summary" == 'summary: missing=0 mismatches=0 remote_missing=0' ]]; then
    add_check "$name" false pass "approved manifest matches installed items"
  else
    add_check "$name" false fail "approved manifest has missing items or mismatches"
  fi
}

if [[ "$(id -u)" == 0 ]]; then
  check_reconcile_plan flatpak-system flatpak-reconcile system
  add_check flatpak-user false unknown "user scope requires running doctor as the owner"
  add_check external-tools false unknown "user scope requires running doctor as the owner"
else
  add_check flatpak-system false unknown "system scope requires a system assessment"
  check_reconcile_plan flatpak-user flatpak-reconcile user
  check_reconcile_plan external-tools developer-tools-reconcile tools
fi

# ------------------------------------------------------------- systemd

failed_system=""
if ! command -v systemctl >/dev/null 2>&1; then
  add_check systemd-system true unknown "systemctl is unavailable"
elif ! failed_system="$(systemctl --failed --no-legend --plain 2>/dev/null)"; then
  add_check systemd-system true unknown "system systemd state is unreadable"
elif [[ -n "$(printf '%s\n' "$failed_system" | awk '$1 != "insta-nix-health-monitor.service" && NF')" ]]; then
  failed_system="$(printf '%s\n' "$failed_system" | awk '$1 != "insta-nix-health-monitor.service" && NF')"
  count="$(printf '%s\n' "$failed_system" | wc -l)"
  first="$(printf '%s\n' "$failed_system" | awk '{print $1}' | head -n3 | paste -sd ', ' -)"
  add_check systemd-system true fail "$count failed system unit(s): $first"
else
  add_check systemd-system true pass "no failed system units"
fi

failed_user=""
if ! command -v systemctl >/dev/null 2>&1; then
  add_check systemd-user false unknown "systemctl is unavailable"
elif ! failed_user="$(systemctl --user --failed --no-legend --plain 2>/dev/null)"; then
  add_check systemd-user false unknown "user bus unavailable; user units not evaluated"
elif [[ -n "$failed_user" ]]; then
  count="$(printf '%s\n' "$failed_user" | wc -l)"
  first="$(printf '%s\n' "$failed_user" | awk '{print $1}' | head -n3 | paste -sd ', ' -)"
  add_check systemd-user false fail "$count failed user unit(s): $first"
else
  add_check systemd-user false pass "no failed user units"
fi

# ------------------------------------------------------------- network

if ! command -v ip >/dev/null 2>&1; then
  add_check network false unknown "ip command is unavailable"
elif ! routes="$(ip -o route show default 2>/dev/null)"; then
  add_check network false unknown "default route is unreadable"
elif [[ -z "$routes" ]]; then
  add_check network false warn "no default route"
else
  add_check network false pass "default route present"
fi

resolv="$root/etc/resolv.conf"
if [[ ! -r "$resolv" ]]; then
  add_check dns false unknown "resolver configuration is unavailable"
elif grep -qE '^[[:space:]]*nameserver[[:space:]]+' "$resolv"; then
  add_check dns false pass "resolver has a nameserver"
else
  add_check dns false warn "resolver has no nameserver"
fi

# ----------------------------------------------------------------- ssh

ssh_required=0
required_for ssh && ssh_required=1
if (( !ssh_required )); then
  add_check ssh false pass "SSH checks are not required for $profile"
else
  ssh_config="$root/etc/ssh/sshd_config"
  ssh_port="22"
  if [[ -r "$ssh_config" ]]; then
    parsed_port="$(awk 'tolower($1) == "port" { print $2; exit }' "$ssh_config")"
    [[ "$parsed_port" =~ ^[0-9]+$ ]] && ssh_port="$parsed_port"
  fi

  ssh_problems=()
  ssh_warnings=()
  ssh_unknown=0

  if ! command -v ss >/dev/null 2>&1; then
    ssh_unknown=1
  elif ! listeners="$(ss -ltn 2>/dev/null)"; then
    ssh_unknown=1
  elif ! grep -qE "[:.]${ssh_port}[[:space:]]" <<<"$listeners"; then
    ssh_problems+=("no listener on port $ssh_port")
  fi

  if [[ ! -r "$ssh_config" ]]; then
    ssh_unknown=1
  else
    password_auth=""
    permit_root=""
    allow_users=""
    for config in "$ssh_config" "$root"/etc/ssh/sshd_config.d/*.conf; do
      [[ -r "$config" ]] || continue
      value="$(awk 'tolower($1) == "passwordauthentication" { print tolower($2) }' "$config" | tail -n1)"
      [[ -n "$value" ]] && password_auth="$value"
      value="$(awk 'tolower($1) == "permitrootlogin" { print tolower($2) }' "$config" | tail -n1)"
      [[ -n "$value" ]] && permit_root="$value"
      value="$(awk 'tolower($1) == "allowusers" { $1=""; print }' "$config" | tail -n1)"
      [[ -n "${value//[[:space:]]/}" ]] && allow_users="$value"
    done

    case "$password_auth" in
      no) ;;
      yes) ssh_problems+=("password authentication is enabled") ;;
      *) ssh_unknown=1 ;;
    esac
    if [[ "$permit_root" != "no" ]]; then
      ssh_warnings+=("PermitRootLogin is ${permit_root:-unset}")
    fi
    if [[ -z "${allow_users//[[:space:]]/}" ]]; then
      ssh_warnings+=("AllowUsers is unset")
    fi
  fi

  user_home="$(awk -F: '$3 == 1000 { print $6; exit }' "$root/etc/passwd" 2>/dev/null)"
  if [[ -n "$user_home" ]]; then
    authorized_keys="$root$user_home/.ssh/authorized_keys"
    if [[ ! -s "$authorized_keys" ]]; then
      ssh_warnings+=("authorized_keys is absent for uid 1000")
    fi
  fi

  if (( ${#ssh_problems[@]} > 0 )); then
    detail="$(printf '%s; ' "${ssh_problems[@]}")"
    add_check ssh true fail "${detail%; }"
  elif (( ssh_unknown )); then
    add_check ssh true unknown "SSH listener or effective authentication policy is unreadable"
  elif (( ${#ssh_warnings[@]} > 0 )); then
    detail="$(printf '%s; ' "${ssh_warnings[@]}")"
    add_check ssh true warn "${detail%; }"
  else
    add_check ssh true pass "listener on port $ssh_port; password login disabled"
  fi
fi

# ------------------------------------------------------------ toolchain

if [[ "$profile" != "laptop" ]]; then
  add_check toolchain false pass "toolchain checks are not required for $profile"
else
  tool_commands=(
    gcc g++ clang gdb cmake ninja make pkg-config
    python3 pip3 node pnpm yarn
    rustc cargo rustfmt cargo-clippy
    restic git jq with-nix-runtime
  )
  missing_tools=()
  for tool in "${tool_commands[@]}"; do
    command -v "$tool" >/dev/null 2>&1 || missing_tools+=("$tool")
  done
  if (( ${#missing_tools[@]} > 0 )); then
    add_check toolchain true fail "missing tools: ${missing_tools[*]}"
  else
    add_check toolchain true pass "all required toolchain commands resolve"
  fi
fi

# --------------------------------------------------------------- backup

backup_status="$root/var/lib/insta-nix/backup/status.json"
if [[ ! -e "$backup_status" ]]; then
  add_check backup false unknown "backup status is absent; backup is not enrolled"
else
  last_success=""
  backup_error=""
  if command -v jq >/dev/null 2>&1; then
    if ! last_success="$(jq -er '.last_success // empty' "$backup_status" 2>/dev/null)"; then
      backup_error="backup status is malformed"
    fi
  else
    last_success="$(sed -n 's/.*"last_success"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$backup_status" | head -n1)"
  fi

  if [[ -n "$backup_error" ]]; then
    add_check backup true fail "$backup_error"
  elif [[ -z "$last_success" ]]; then
    add_check backup true fail "backup status has no last_success timestamp"
  elif ! last_epoch="$(date -u -d "$last_success" +%s 2>/dev/null)"; then
    add_check backup true fail "backup last_success is not a valid timestamp"
  else
    now_epoch="$(date -u +%s)"
    age_seconds=$((now_epoch - last_epoch))
    if (( age_seconds < 0 )); then
      add_check backup true warn "backup timestamp is in the future"
    elif (( age_seconds > backup_max_age_hours * 3600 )); then
      add_check backup true fail \
        "backup is $((age_seconds / 3600))h old; limit is ${backup_max_age_hours}h"
    else
      add_check backup true pass "last backup was $((age_seconds / 3600))h ago"
    fi
  fi
fi

# C04 independent integrity check and restore-drill status.
backup_check_status="$root/var/lib/insta-nix/backup/check-status.json"
if [[ ! -e "$backup_check_status" ]]; then
  add_check backup-check false unknown "integrity check status is absent"
else
  check_result=""
  check_last_success=""
  check_full=""
  check_mode=""
  check_malformed=0
  if command -v jq >/dev/null 2>&1; then
    if ! check_result="$(jq -er '.result // empty' "$backup_check_status" 2>/dev/null)"; then check_malformed=1; fi
    if ! check_last_success="$(jq -er '.last_success // empty' "$backup_check_status" 2>/dev/null)"; then check_malformed=1; fi
    check_full="$(jq -r '.full // false' "$backup_check_status" 2>/dev/null || true)"
    check_mode="$(jq -r '.check_mode // empty' "$backup_check_status" 2>/dev/null || true)"
  else
    check_malformed=1
  fi
  if (( check_malformed )); then
    add_check backup-check true fail "integrity check status is malformed"
  elif [[ "$check_result" != success ]]; then
    add_check backup-check true fail "latest integrity check did not succeed"
  elif [[ "$check_full" != true || "$check_mode" != full-read-data ]]; then
    add_check backup-check true fail "integrity check is not full-read-data; sampled check cannot imply full coverage"
  elif [[ -z "$check_last_success" ]]; then
    add_check backup-check true fail "integrity check status has no last_success"
  elif ! last_epoch="$(date -u -d "$check_last_success" +%s 2>/dev/null)"; then
    add_check backup-check true fail "integrity check last_success is invalid"
  else
    now_epoch="$(date -u +%s)"
    age_seconds=$((now_epoch - last_epoch))
    if (( age_seconds < 0 )); then
      add_check backup-check true warn "integrity check timestamp is in the future"
    elif (( age_seconds > backup_check_max_age_hours * 3600 )); then
      add_check backup-check true fail "integrity check is stale"
    else
      add_check backup-check true pass "full integrity check is fresh"
    fi
  fi
fi

restore_status="$root/var/lib/insta-nix/backup/restore-drill-status.json"
if [[ ! -e "$restore_status" ]]; then
  add_check restore-drill false unknown "restore drill status is absent"
else
  restore_result=""
  restore_last_success=""
  restore_malformed=0
  if command -v jq >/dev/null 2>&1; then
    if ! restore_result="$(jq -er '.result // empty' "$restore_status" 2>/dev/null)"; then restore_malformed=1; fi
    if ! restore_last_success="$(jq -er '.last_success // empty' "$restore_status" 2>/dev/null)"; then restore_malformed=1; fi
  else
    restore_malformed=1
  fi
  if (( restore_malformed )); then
    add_check restore-drill true fail "restore drill status is malformed"
  elif [[ "$restore_result" != success ]]; then
    add_check restore-drill true fail "latest restore drill did not succeed"
  elif [[ -z "$restore_last_success" ]]; then
    add_check restore-drill true fail "restore drill status has no last_success"
  elif ! last_epoch="$(date -u -d "$restore_last_success" +%s 2>/dev/null)"; then
    add_check restore-drill true fail "restore drill last_success is invalid"
  else
    now_epoch="$(date -u +%s)"
    age_seconds=$((now_epoch - last_epoch))
    if (( age_seconds < 0 )); then
      add_check restore-drill true warn "restore drill timestamp is in the future"
    elif (( age_seconds > restore_drill_max_age_hours * 3600 )); then
      add_check restore-drill true fail "restore drill is stale"
    else
      add_check restore-drill true pass "staged restore drill is fresh"
    fi
  fi
fi

# ------------------------------------------------------------------ gpu

render_count=0
for node in "$root"/dev/dri/renderD*; do
  [[ -e "$node" ]] && render_count=$((render_count + 1))
done
if (( render_count > 0 )); then
  add_check gpu false pass "$render_count render device node(s) available"
else
  add_check gpu false unknown "no DRM render device node is available"
fi

# ---------------------------------------------------------------- smart

smart_devices=0
smart_passed=0
smart_failed=0
smart_unknown=0
if ! command -v smartctl >/dev/null 2>&1; then
  add_check smart false unknown "smartctl is unavailable"
elif ! scan="$(smartctl --scan 2>/dev/null)"; then
  add_check smart false unknown "SMART device scan failed"
else
  devices=()
  while read -r device _; do
    [[ "$device" == /dev/* ]] && devices+=("$device")
  done <<<"$scan"
  smart_devices=${#devices[@]}

  for device in "${devices[@]:0:4}"; do
    if command -v timeout >/dev/null 2>&1; then
      output="$(timeout 5 smartctl -H "$device" 2>&1)"
    else
      output="$(smartctl -H "$device" 2>&1)"
    fi
    case "$output" in
      *"Permission denied"* | *"Operation not permitted"*)
        smart_unknown=$((smart_unknown + 1))
        ;;
      *"SMART overall-health self-assessment test result: PASSED"* | *"SMART Health Status: OK"*)
        smart_passed=$((smart_passed + 1))
        ;;
      *FAILED*)
        smart_failed=$((smart_failed + 1))
        ;;
      *)
        smart_unknown=$((smart_unknown + 1))
        ;;
    esac
  done

  detail="devices=$smart_devices passed=$smart_passed failed=$smart_failed unknown=$smart_unknown"
  if (( smart_devices == 0 )); then
    add_check smart false unknown "no SMART device was discovered"
  elif (( smart_failed > 0 )); then
    add_check smart false fail "$detail"
  elif (( smart_passed > 0 && smart_unknown == 0 )); then
    add_check smart false pass "$detail"
  elif (( smart_passed > 0 )); then
    add_check smart false warn "$detail"
  else
    add_check smart false unknown "$detail (health requires privileges; not using sudo)"
  fi
fi

# ------------------------------------------------------------- output

required_failures=0
count_pass=0
count_warn=0
count_fail=0
count_unknown=0
for i in "${!check_names[@]}"; do
  status="${check_status[$i]}"
  case "$status" in
    pass) count_pass=$((count_pass + 1)) ;;
    warn) count_warn=$((count_warn + 1)) ;;
    fail) count_fail=$((count_fail + 1)) ;;
    unknown) count_unknown=$((count_unknown + 1)) ;;
  esac
  if [[ "${check_required[$i]}" == "true" && ( "$status" == "fail" || "$status" == "unknown" ) ]]; then
    required_failures=$((required_failures + 1))
  fi
done

overall="pass"
(( required_failures > 0 )) && overall="fail"

if (( json )); then
  printf '{\n'
  printf '  "schema": %d,\n' "$schema"
  printf '  "generated_at": %s,\n' "$(json_str "$(now_iso)")"
  printf '  "profile": %s,\n' "$(json_str "$profile")"
  printf '  "profile_source": %s,\n' "$(json_str "$profile_source")"
  if [[ "$include_identifiers" == 1 ]]; then
    printf '  "redacted": false,\n'
  else
    printf '  "redacted": true,\n'
  fi
  printf '  "status": %s,\n' "$(json_str "$overall")"
  printf '  "summary": {"pass": %d, "warn": %d, "fail": %d, "unknown": %d, "required_failures": %d},\n' \
    "$count_pass" "$count_warn" "$count_fail" "$count_unknown" "$required_failures"

  printf '  "inventory": {\n'
  printf '    "machine": {\n'
  printf '      "architecture": %s,\n' "$(json_str "$machine_arch")"
  printf '      "kernel_release": %s,\n' "$(json_str "$machine_kernel")"
  printf '      "hostname": %s,\n' "$(json_str "$(redact "$machine_hostname")")"
  printf '      "current_system": %s,\n' "$(json_str "$(redact "$machine_current")")"
  printf '      "booted_system": %s,\n' "$(json_str "$(redact "$machine_booted")")"
  printf '      "requested_system": %s,\n' "$(json_str "$(redact "$machine_requested")")"
  printf '      "zram_active": %s,\n' "$(json_str "$zram_active")"
  printf '      "swapfile_active": %s,\n' "$(json_str "$swapfile_active")"
  printf '      "gpu_render_nodes": %d,\n' "$render_count"
  printf '      "smart_devices": %d,\n' "$smart_devices"
  printf '      "mounts": ['
  for i in "${!machine_targets[@]}"; do
    (( i > 0 )) && printf ','
    printf '\n        {"target": %s, "maj_min": %s, "uuid": %s, "fstype": %s, "mounted": %s}' \
      "$(json_str "${machine_targets[$i]}")" \
      "$(json_str "${machine_majmins[$i]}")" \
      "$(json_str "$(redact "${machine_uuids[$i]}")")" \
      "$(json_str "${machine_fstypes[$i]}")" \
      "${machine_mounted[$i]}"
  done
  printf '\n      ]\n'
  printf '    },\n'
  printf '    "policy": {\n'
  printf '      "source": %s,\n' "$(json_str "$fstab")"
  printf '      "swap_device": %s,\n' "$(json_str "$(redact "$expected_swap_file")")"
  printf '      "mounts": ['
  for i in "${!policy_targets[@]}"; do
    (( i > 0 )) && printf ','
    printf '\n        {"target": %s, "fstype": %s, "device": %s, "uuid": %s, "options": %s, "maj_min": %s}' \
      "$(json_str "${policy_targets[$i]}")" \
      "$(json_str "${policy_fstypes[$i]}")" \
      "$(json_str "$(redact "${policy_devices[$i]}")")" \
      "$(json_str "$(redact "${policy_uuids[$i]}")")" \
      "$(json_str "${policy_options[$i]}")" \
      "$(json_str "${policy_majmins[$i]}")"
  done
  printf '\n      ]\n'
  printf '    }\n'
  printf '  },\n'

  printf '  "checks": ['
  for i in "${!check_names[@]}"; do
    (( i > 0 )) && printf ','
    printf '\n    {"name": %s, "required": %s, "status": %s, "detail": %s, "timestamp": %s}' \
      "$(json_str "${check_names[$i]}")" \
      "${check_required[$i]}" \
      "$(json_str "${check_status[$i]}")" \
      "$(json_str "${check_detail[$i]}")" \
      "$(json_str "${check_ts[$i]}")"
  done
  printf '\n  ]\n'
  printf '}\n'
else
  printf 'Insta-Nix doctor\n'
  printf 'Profile: %s (%s)\n' "$profile" "$profile_source"
  printf 'Generated: %s\n\n' "$(now_iso)"
  printf 'Checks\n'
  for i in "${!check_names[@]}"; do
    marker="$(printf '%s' "${check_status[$i]}" | tr '[:lower:]' '[:upper:]')"
    required="optional"
    [[ "${check_required[$i]}" == "true" ]] && required="required"
    printf '  %-7s %-18s %-8s %s\n' "$marker" "${check_names[$i]}" "$required" "${check_detail[$i]}"
  done
  printf '\nSummary: %d pass, %d warn, %d fail, %d unknown; required failures: %d\n' \
    "$count_pass" "$count_warn" "$count_fail" "$count_unknown" "$required_failures"

  printf '\nInventory (machine facts)\n'
  printf '  architecture: %s\n' "$machine_arch"
  printf '  kernel: %s\n' "$machine_kernel"
  printf '  hostname: %s\n' "$(redact "$machine_hostname")"
  printf '  current system: %s\n' "$(redact "$machine_current")"
  printf '  booted system: %s\n' "$(redact "$machine_booted")"
  printf '  requested system: %s\n' "$(redact "$machine_requested")"
  printf '  swap: zram=%s swapfile=%s\n' "$zram_active" "$swapfile_active"
  printf '  gpu render nodes: %d\n' "$render_count"
  printf '  smart devices: %d\n' "$smart_devices"

  printf '\nDesired policy (%s)\n' "$fstab"
  for i in "${!policy_targets[@]}"; do
    printf '  %-12s %-6s uuid=%s maj:min=%s\n' \
      "${policy_targets[$i]}" "${policy_fstypes[$i]}" \
      "$(redact "${policy_uuids[$i]}")" "${policy_majmins[$i]}"
  done
fi

(( required_failures > 0 )) && exit 1
exit 0
