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

@test "release preparation rejects incomplete validation before creating artifacts" {
  local repo="$BATS_TEST_TMPDIR/builder" revision
  mkdir -p "$repo/install"
  cp "$REPO_ROOT"/install/*.py "$REPO_ROOT/install/prepare-release.sh" "$repo/install/"
  printf '{}\n' > "$repo/flake.lock"
  git -C "$repo" init -q
  git -C "$repo" add .
  git -C "$repo" -c user.name=fixture -c user.email=fixture@example.invalid commit -qm fixture
  revision="$(git -C "$repo" rev-parse HEAD)"
  printf '{"schema":1,"commit":"%s","overall":"pass","architecture":"x86_64-linux","profiles":["laptop","laptop-base"],"checks":[]}\n' "$revision" > "$BATS_TEST_TMPDIR/report.json"
  run env INSTA_NIX_VALIDATION_REPORT="$BATS_TEST_TMPDIR/report.json" bash "$repo/install/prepare-release.sh" "$revision" laptop "$BATS_TEST_TMPDIR/output"
  [ "$status" -ne 0 ]
  [[ "$output" == *"invalid validation report"* ]]
  [ ! -e "$BATS_TEST_TMPDIR/output" ]
  PYTHONPATH="$REPO_ROOT/install" PYTHONDONTWRITEBYTECODE=1 python3 - "$revision" > "$BATS_TEST_TMPDIR/report.json" <<'PY'
import json, sys
from orchestration_checks import REQUIRED_CHECKS
json.dump({"schema": 1, "commit": sys.argv[1], "overall": "pass", "architecture": "x86_64-linux",
           "profiles": ["laptop", "laptop-base"], "checks": [
               {"id": name, "required": True, "status": "pass"} for name in sorted(REQUIRED_CHECKS)]}, sys.stdout)
PY
  run env INSTA_NIX_VALIDATION_REPORT="$BATS_TEST_TMPDIR/report.json" bash "$repo/install/prepare-release.sh" "$revision" minimal "$BATS_TEST_TMPDIR/wrong-host"
  [ "$status" -ne 0 ]
  [[ "$output" == *"invalid validation report"* ]]
  [ ! -e "$BATS_TEST_TMPDIR/wrong-host" ]
  mkdir "$BATS_TEST_TMPDIR/bin"
  printf '#!%s\nprintf called > "$BATS_TEST_TMPDIR/nix-called"\nexit 42\n' "$(command -v bash)" > "$BATS_TEST_TMPDIR/bin/nix"
  chmod +x "$BATS_TEST_TMPDIR/bin/nix"
  export BATS_TEST_TMPDIR
  run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" INSTA_NIX_VALIDATION_REPORT="$BATS_TEST_TMPDIR/report.json" bash "$repo/install/prepare-release.sh" "$revision" laptop "$BATS_TEST_TMPDIR/valid-output"
  [ "$status" -eq 42 ]
  [ -f "$BATS_TEST_TMPDIR/nix-called" ]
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
