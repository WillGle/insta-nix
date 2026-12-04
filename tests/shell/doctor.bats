#!/usr/bin/env bats

setup() {
  doctor="$REPO_ROOT/scripts/doctor.sh"
  root="$BATS_TEST_TMPDIR/root"
  bin="$BATS_TEST_TMPDIR/bin"
  fake="$BATS_TEST_TMPDIR/fake"
  bash_bin="$(command -v bash)"

  mkdir -p \
    "$root/etc/ssh" \
    "$root/proc" \
    "$root/run/current-system" \
    "$root/nix/var/nix/profiles" \
    "$root/home/will/.ssh" \
    "$root/dev/dri" \
    "$root/var/lib/insta-nix/backup" \
    "$bin" \
    "$fake/mounts"

  printf 'fixture-host\n' >"$root/etc/hostname"
  printf 'root:x:0:0:root:/root:/bin/sh\nwill:x:1000:100:will:/home/will:/bin/sh\n' >"$root/etc/passwd"
  printf 'nameserver 127.0.0.53\n' >"$root/etc/resolv.conf"
  printf 'Port 2222\nPasswordAuthentication no\nPermitRootLogin no\nAllowUsers will\n' >"$root/etc/ssh/sshd_config"
  printf 'ssh-ed25519 AAAA fixture\n' >"$root/home/will/.ssh/authorized_keys"

  ln -s "$root/run/current-system" "$root/run/booted-system"
  ln -s "$root/run/current-system" "$root/nix/var/nix/profiles/system"

  printf '%s\n' \
    '/dev/disk/by-uuid/UUID-ROOT / ext4 noatime 0 1' \
    '/dev/disk/by-uuid/UUID-ESP /boot vfat fmask=0077 0 2' \
    '/dev/disk/by-uuid/UUID-VAULT /mnt/vault ext4 nofail 0 2' \
    '/var/lib/swapfile none swap defaults 0 0' >"$root/etc/fstab"

  printf '%s\n' \
    '/dev/disk/by-uuid/UUID-ROOT 259:2' \
    '/dev/disk/by-uuid/UUID-ESP 259:1' \
    '/dev/disk/by-uuid/UUID-VAULT 259:5' >"$fake/lsblk"

  printf '%s\n' '259:2 UUID-ROOT ext4' >"$fake/mounts/_"
  printf '%s\n' '259:1 UUID-ESP vfat' >"$fake/mounts/_boot"
  printf '%s\n' '259:5 UUID-VAULT ext4' >"$fake/mounts/_mnt_vault"

  printf '%s\n' \
    'Filename Type Size Used Priority' \
    '/dev/zram0 partition 1048576 0 100' \
    '/var/lib/swapfile file 1048576 0 -1' >"$root/proc/swaps"

  printf '100000000000\n' >"$fake/df_avail"
  printf '10000000\n' >"$fake/df_iavail"
  printf '%s\n' 'LISTEN 0 128 0.0.0.0:2222 0.0.0.0:*' >"$fake/ss"
  printf '%s\n' 'default via 192.0.2.1 dev eth0 proto dhcp' >"$fake/route"
  : >"$fake/failed-system"
  : >"$fake/failed-user"

  : >"$root/dev/dri/renderD128"

  cat >"$bin/findmnt" <<'EOF'
#!/usr/bin/env bash
set -u
target=""
previous=""
for argument in "$@"; do
  [[ "$previous" == "--mountpoint" ]] && target="$argument"
  previous="$argument"
done
key="${target//\//_}"
file="$FAKE_DIR/mounts/$key"
[[ -f "$file" ]] || exit 1
cat "$file"
EOF

  cat >"$bin/lsblk" <<'EOF'
#!/usr/bin/env bash
set -u
device="${!#}"
awk -v device="$device" '$1 == device { print $2; found = 1 } END { exit !found }' "$FAKE_DIR/lsblk"
EOF

  cat >"$bin/df" <<'EOF'
#!/usr/bin/env bash
set -u
mode="avail"
for argument in "$@"; do
  [[ "$argument" == *iavail* ]] && mode="iavail"
done
file="$FAKE_DIR/df_$mode"
[[ -f "$file" ]] || exit 1
cat "$file"
EOF

  cat >"$bin/systemctl" <<'EOF'
#!/usr/bin/env bash
set -u
if [[ " $* " == *" --user "* ]]; then
  [[ "${FAKE_USER_BUS:-up}" == "down" ]] && {
    echo "Failed to connect to bus" >&2
    exit 1
  }
  file="$FAKE_DIR/failed-user"
else
  file="$FAKE_DIR/failed-system"
fi
[[ -f "$file" ]] && cat "$file"
exit 0
EOF

  cat >"$bin/ss" <<'EOF'
#!/usr/bin/env bash
set -u
cat "$FAKE_DIR/ss"
EOF

  cat >"$bin/ip" <<'EOF'
#!/usr/bin/env bash
set -u
cat "$FAKE_DIR/route"
EOF

  cat >"$bin/smartctl" <<'EOF'
#!/usr/bin/env bash
set -u
if [[ "${1:-}" == "--scan" ]]; then
  [[ -f "$FAKE_DIR/smart-scan" ]] && cat "$FAKE_DIR/smart-scan"
  exit 0
fi
if [[ "${1:-}" == "-H" ]]; then
  if [[ -f "$FAKE_DIR/smart-health" ]]; then
    cat "$FAKE_DIR/smart-health"
    exit 0
  fi
  echo "Permission denied" >&2
  exit 2
fi
exit 0
EOF

  for tool in \
    gcc g++ clang gdb cmake ninja make pkg-config \
    python3 pip3 node pnpm yarn \
    rustc cargo rustfmt cargo-clippy \
    restic git with-nix-runtime; do
    printf '#!/bin/sh\nexit 0\n' >"$bin/$tool"
    chmod +x "$bin/$tool"
  done

  # Nix builds have no /usr/bin/env; point fixtures at the test bash.
  for script in "$bin"/*; do
    sed -i "1s|^#!.*|#!$bash_bin|" "$script"
  done

  chmod +x "$bin"/*
}

run_doctor() {
  run env \
    PATH="$bin:$PATH" \
    FAKE_DIR="$fake" \
    DOCTOR_ROOT="$root" \
    bash "$doctor" --json "$@"
}

@test "healthy laptop emits schema 1 and passes required checks" {
  run_doctor --profile laptop

  [ "$status" -eq 0 ]
  jq -e '.schema == 1' <<<"$output" >/dev/null
  jq -e '.profile == "laptop"' <<<"$output" >/dev/null
  jq -e '.redacted == true' <<<"$output" >/dev/null
  jq -e '.status == "pass"' <<<"$output" >/dev/null
  jq -e '.summary.required_failures == 0' <<<"$output" >/dev/null
  jq -e '[.checks[] | select(.required and (.status == "fail" or .status == "unknown"))] | length == 0' \
    <<<"$output" >/dev/null
  jq -e 'all(.checks[];
    (.name | type == "string") and
    (.required | type == "boolean") and
    ((.status == "pass") or (.status == "warn") or (.status == "fail") or (.status == "unknown")) and
    (.detail | type == "string") and
    (.timestamp | type == "string"))' <<<"$output" >/dev/null
  jq -e '.checks[] | select(.name == "storage-vault") | .required == true and .status == "pass"' \
    <<<"$output" >/dev/null
  jq -e '.checks[] | select(.name == "toolchain") | .required == true and .status == "pass"' \
    <<<"$output" >/dev/null
  jq -e '.checks[] | select(.name == "backup") | .required == false and .status == "unknown"' \
    <<<"$output" >/dev/null
}

@test "laptop-base does not require Vault, zram, GPU or toolchain" {
  rm -f "$fake/mounts/_mnt_vault" "$root/dev/dri/renderD128"
  printf '%s\n' \
    'Filename Type Size Used Priority' \
    '/var/lib/swapfile file 1048576 0 -1' >"$root/proc/swaps"

  run_doctor --profile laptop-base

  [ "$status" -eq 0 ]
  jq -e '.profile == "laptop-base"' <<<"$output" >/dev/null
  jq -e '.checks[] | select(.name == "storage-vault") | .required == false and .status == "warn"' \
    <<<"$output" >/dev/null
  jq -e '.checks[] | select(.name == "swap") | .required == true and .status == "pass"' \
    <<<"$output" >/dev/null
  jq -e '.checks[] | select(.name == "toolchain") | .required == false and .status == "pass"' \
    <<<"$output" >/dev/null
  jq -e '.checks[] | select(.name == "gpu") | .required == false and .status == "unknown"' \
    <<<"$output" >/dev/null
}

@test "missing Vault fails the laptop profile" {
  rm -f "$fake/mounts/_mnt_vault"

  run_doctor --profile laptop

  [ "$status" -eq 1 ]
  jq -e '.checks[] | select(.name == "storage-vault") | .required == true and .status == "fail"' \
    <<<"$output" >/dev/null
}

@test "wrong UUID fails the root storage check" {
  printf '%s\n' '259:2 UUID-WRONG ext4' >"$fake/mounts/_"

  run_doctor --profile laptop

  [ "$status" -eq 1 ]
  jq -e '.checks[] | select(.name == "storage-root") | .status == "fail"' <<<"$output" >/dev/null
  jq -e '.checks[] | select(.name == "storage-root") | .detail | contains("UUID mismatch")' \
    <<<"$output" >/dev/null
}

@test "malformed command output is unknown, not pass" {
  printf '%s\n' 'garbage' >"$fake/mounts/_"

  run_doctor --profile laptop

  [ "$status" -eq 1 ]
  jq -e '.checks[] | select(.name == "storage-root") | .required == true and .status == "unknown"' \
    <<<"$output" >/dev/null
}

@test "unavailable user bus is an optional unknown" {
  run env \
    PATH="$bin:$PATH" \
    FAKE_DIR="$fake" \
    FAKE_USER_BUS=down \
    DOCTOR_ROOT="$root" \
    bash "$doctor" --json --profile laptop

  [ "$status" -eq 0 ]
  jq -e '.checks[] | select(.name == "systemd-user") | .required == false and .status == "unknown"' \
    <<<"$output" >/dev/null
}

@test "a failed system service fails the required systemd check" {
  printf '%s\n' 'example.service loaded failed failed' >"$fake/failed-system"

  run_doctor --profile laptop

  [ "$status" -eq 1 ]
  jq -e '.checks[] | select(.name == "systemd-system") | .required == true and .status == "fail"' \
    <<<"$output" >/dev/null
}

@test "absent backup is optional unknown" {
  run_doctor --profile laptop

  [ "$status" -eq 0 ]
  jq -e '.checks[] | select(.name == "backup") | .required == false and .status == "unknown"' \
    <<<"$output" >/dev/null
}

@test "malformed backup status is a required failure" {
  printf '%s\n' '{not json' >"$root/var/lib/insta-nix/backup/status.json"

  run_doctor --profile laptop

  [ "$status" -eq 1 ]
  jq -e '.checks[] | select(.name == "backup") | .required == true and .status == "fail"' \
    <<<"$output" >/dev/null
}

@test "stale backup is a required failure" {
  printf '%s\n' '{"last_success": "2000-01-01T00:00:00Z"}' \
    >"$root/var/lib/insta-nix/backup/status.json"

  run_doctor --profile laptop

  [ "$status" -eq 1 ]
  jq -e '.checks[] | select(.name == "backup") | .required == true and .status == "fail"' \
    <<<"$output" >/dev/null
}

@test "low root free space fails capacity" {
  printf '1024\n' >"$fake/df_avail"

  run_doctor --profile laptop

  [ "$status" -eq 1 ]
  jq -e '.checks[] | select(.name == "root-capacity") | .required == true and .status == "fail"' \
    <<<"$output" >/dev/null
}

@test "SMART permission denial is an optional unknown" {
  printf '%s\n' '/dev/nvme0 -d nvme' >"$fake/smart-scan"
  printf '%s\n' 'Permission denied' >"$fake/smart-health"

  run_doctor --profile laptop

  [ "$status" -eq 0 ]
  jq -e '.checks[] | select(.name == "smart") | .required == false and .status == "unknown"' \
    <<<"$output" >/dev/null
}

@test "missing authorized_keys warns without failing SSH" {
  rm -f "$root/home/will/.ssh/authorized_keys"

  run_doctor --profile laptop

  [ "$status" -eq 0 ]
  jq -e '.checks[] | select(.name == "ssh") | .required == true and .status == "warn"' \
    <<<"$output" >/dev/null
}

@test "identifiers are redacted unless explicitly requested" {
  run_doctor --profile laptop

  [ "$status" -eq 0 ]
  [[ "$output" != *"UUID-ROOT"* ]]
  [[ "$output" != *"UUID-VAULT"* ]]
  [[ "$output" != *"fixture-host"* ]]

  run env \
    PATH="$bin:$PATH" \
    FAKE_DIR="$fake" \
    DOCTOR_ROOT="$root" \
    DOCTOR_INCLUDE_IDENTIFIERS=1 \
    bash "$doctor" --json --profile laptop

  [ "$status" -eq 0 ]
  [[ "$output" == *"UUID-ROOT"* ]]
  [[ "$output" == *"fixture-host"* ]]
}

@test "invalid CLI exits 2" {
  run bash "$doctor" --bogus
  [ "$status" -eq 2 ]
  [[ "$output" == *"unknown argument"* ]]

  run bash "$doctor" --profile unsupported
  [ "$status" -eq 2 ]
  [[ "$output" == *"unknown profile"* ]]
}

@test "desired release distinguishes matching, pending reboot, drift and dirty checkout" {
  mkdir -p "$root/etc/insta-nix" "$root/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-nixos-system-fixture" "$root/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-nixos-system-old" "$root/checkout"
  desired='/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-nixos-system-fixture'
  old='/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-nixos-system-old'
  printf '{"schema":1,"revision":"%040d","system":"%s"}\n' 1 "$desired" >"$root/etc/insta-nix/desired-release.json"
  rm -rf "$root/run/current-system" "$root/run/booted-system" "$root/nix/var/nix/profiles/system"
  ln -s "$root$desired" "$root/run/current-system"
  ln -s "$root$desired" "$root/run/booted-system"
  ln -s "$root$desired" "$root/nix/var/nix/profiles/system"
  cat >"$bin/git" <<EOF_GIT
#!$bash_bin
case "\$*" in
  *rev-parse*) cat "$fake/git-head" ;;
  *status*) cat "$fake/git-status" ;;
  *) exit 1 ;;
esac
EOF_GIT
  chmod +x "$bin/git"
  printf '%040d\n' 1 >"$fake/git-head"
  : >"$fake/git-status"
  run env PATH="$bin:$PATH" FAKE_DIR="$fake" DOCTOR_ROOT="$root" DOCTOR_CHECKOUT="$root/checkout" bash "$doctor" --json --profile laptop
  jq -e '.checks[] | select(.name == "release-drift") | .status == "pass"' <<<"$output" >/dev/null
  jq -e '.checks[] | select(.name == "checkout-drift") | .status == "pass"' <<<"$output" >/dev/null
  printf '%040d\n' 2 >"$fake/git-head"
  run env PATH="$bin:$PATH" FAKE_DIR="$fake" DOCTOR_ROOT="$root" DOCTOR_CHECKOUT="$root/checkout" bash "$doctor" --json --profile laptop
  jq -e '.checks[] | select(.name == "checkout-drift") | .status == "fail"' <<<"$output" >/dev/null
  printf '%040d\n' 1 >"$fake/git-head"
  rm "$root/run/booted-system"
  ln -s "$root$old" "$root/run/booted-system"
  printf ' M file\n' >"$fake/git-status"
  run env PATH="$bin:$PATH" FAKE_DIR="$fake" DOCTOR_ROOT="$root" DOCTOR_CHECKOUT="$root/checkout" bash "$doctor" --json --profile laptop
  jq -e '.checks[] | select(.name == "release-drift") | .status == "warn" and (.detail | contains("reboot"))' <<<"$output" >/dev/null
  jq -e '.checks[] | select(.name == "checkout-drift") | .status == "fail"' <<<"$output" >/dev/null
  rm "$root/run/current-system"
  ln -s "$root$old" "$root/run/current-system"
  run env PATH="$bin:$PATH" FAKE_DIR="$fake" DOCTOR_ROOT="$root" DOCTOR_CHECKOUT="$root/checkout" bash "$doctor" --json --profile laptop
  jq -e '.checks[] | select(.name == "release-drift") | .status == "fail"' <<<"$output" >/dev/null
  printf '{"schema":1,"revision":"main","system":"%s"}\n' "$desired" >"$root/etc/insta-nix/desired-release.json"
  run env PATH="$bin:$PATH" FAKE_DIR="$fake" DOCTOR_ROOT="$root" DOCTOR_CHECKOUT="$root/checkout" bash "$doctor" --json --profile laptop
  jq -e '.checks[] | select(.name == "release-drift") | .status == "unknown"' <<<"$output" >/dev/null
}

@test "monitor failure does not cause self-sustaining failed-unit alerts" {
  printf '%s\n' 'insta-nix-health-monitor.service loaded failed failed prior check' >"$fake/failed-system"
  run_doctor --profile laptop
  jq -e '.checks[] | select(.name == "systemd-system") | .status == "pass"' <<<"$output" >/dev/null
  printf '%s\n' 'other.service loaded failed failed fixture' >>"$fake/failed-system"
  run_doctor --profile laptop
  jq -e '.checks[] | select(.name == "systemd-system") | .status == "fail" and (.detail | contains("other.service"))' <<<"$output" >/dev/null
}

@test "app drift uses bounded read-only plans and reports mismatches" {
  cat >"$bin/id" <<'MOCK'
#!/bin/sh
printf '1000\n'
MOCK
  cat >"$bin/flatpak-reconcile" <<'MOCK'
#!/bin/sh
[ "$*" = '--plan --read-only --user' ] || exit 2
printf 'summary: missing=0 mismatches=0 remote_missing=0\n'
MOCK
  cat >"$bin/developer-tools-reconcile" <<'MOCK'
#!/bin/sh
[ "$*" = '--plan --read-only' ] || exit 2
printf 'summary: installed=1 missing=1 mismatches=0\n'
MOCK
  chmod +x "$bin/id" "$bin/flatpak-reconcile" "$bin/developer-tools-reconcile"
  run_doctor --profile laptop
  jq -e '.checks[] | select(.name == "flatpak-user") | .status == "pass"' <<<"$output" >/dev/null
  jq -e '.checks[] | select(.name == "external-tools") | .status == "fail"' <<<"$output" >/dev/null
}
