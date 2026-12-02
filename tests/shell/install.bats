#!/usr/bin/env bats

setup() {
  install="$REPO_ROOT/install.sh"
}

@test "install.sh prints usage" {
  run bash "$install" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage:"* ]]
}

@test "install.sh requires a disk" {
  run bash "$install"
  [ "$status" -eq 2 ]
  [[ "$output" == *"Usage:"* ]]
}

@test "install.sh rejects unknown arguments" {
  run bash "$install" --unknown
  [ "$status" -eq 1 ]
  [[ "$output" == *"unknown argument"* ]]
}

@test "remote preflight rejects an enumerated disk path" {
  run bash "$REPO_ROOT/install/preflight.sh" /dev/nvme0n1 SERIAL
  [ "$status" -eq 1 ]
  [[ "$output" == *"/dev/disk/by-id/"* ]]
}

@test "remote release preparation rejects mutable revisions" {
  run bash "$REPO_ROOT/install/prepare-release.sh" main laptop "$BATS_TEST_TMPDIR/release"
  [ "$status" -eq 1 ]
  [[ "$output" == *"full Git commit SHA"* ]]
}

@test "remote install requires an independently obtained release digest" {
  run bash "$REPO_ROOT/install/install-release.sh" "$BATS_TEST_TMPDIR" main
  [ "$status" -eq 1 ]
  [[ "$output" == *"SHA-256"* ]]
}

@test "release checksum validation requires no target disks" {
  local bundle="$BATS_TEST_TMPDIR"
  printf 'closure fixture\n' > "$bundle/closure.nar"
  printf 'git bundle fixture\n' > "$bundle/source.bundle"
  printf 'metadata fixture\n' > "$bundle/release"
  (cd "$bundle" && sha256sum closure.nar source.bundle release > SHA256SUMS)
  local digest
  digest="$(sha256sum < "$bundle/SHA256SUMS")"
  digest="${digest%% *}"

  run bash "$install" "$bundle" "$digest" --check-bundle
  [ "$status" -eq 0 ]

  printf 'modified closure\n' >> "$bundle/closure.nar"
  run bash "$install" "$bundle" "$digest" --check-bundle
  [ "$status" -ne 0 ]
  [[ "$output" == *"closure.nar: FAILED"* ]]
}

@test "release preflight checks the disk argument after reading verified metadata" {
  local bundle="$BATS_TEST_TMPDIR"
  printf '%040d\nlaptop-base\n/nix/store/%032d-nixos-system-fixture\n' 1 1 > "$bundle/release"
  printf '/dev/disk/by-uuid/aaaa\n/dev/disk/by-uuid/bbbb\n/dev/disk/by-uuid/cccc\n' >> "$bundle/release"
  (cd "$bundle" && sha256sum release > SHA256SUMS)
  local digest
  digest="$(sha256sum < "$bundle/SHA256SUMS")"
  digest="${digest%% *}"

  run bash "$install" "$bundle" "$digest" --preflight /dev/nvme0n1 SERIAL
  [ "$status" -eq 1 ]
  [[ "$output" == *"/dev/disk/by-id/"* ]]

  printf 'corrupted metadata\n' >> "$bundle/release"
  run bash "$install" "$bundle" "$digest" --preflight /dev/nvme0n1 SERIAL
  [ "$status" -eq 1 ]
  [[ "$output" == *"release metadata checksum mismatch"* ]]
}
