#!/usr/bin/env bats

setup() {
  fixture="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$fixture/scripts"
  cp "$REPO_ROOT/scripts/validate-release.sh" "$fixture/scripts/validate-release.sh"
  chmod u+w "$fixture/scripts/validate-release.sh"
  git -C "$fixture" init -q
  git -C "$fixture" -c user.name=fixture -c user.email=fixture@example.invalid add scripts/validate-release.sh
  git -C "$fixture" -c user.name=fixture -c user.email=fixture@example.invalid commit -qm fixture
  revision="$(git -C "$fixture" rev-parse HEAD)"
}

@test "explicit commit rejects a different checkout before running validation" {
  run bash "$fixture/scripts/validate-release.sh" --commit 1111111111111111111111111111111111111111 --results "$BATS_TEST_TMPDIR/result.json"
  [ "$status" -eq 2 ]
  [[ "$output" == *'must equal the checked-out full commit SHA'* ]]
  [ ! -e "$BATS_TEST_TMPDIR/result.json" ]
}

@test "explicit commit rejects modified tracked source before running validation" {
  printf '\n# changed\n' >> "$fixture/scripts/validate-release.sh"
  run bash "$fixture/scripts/validate-release.sh" --commit "$revision" --results "$BATS_TEST_TMPDIR/result.json"
  [ "$status" -eq 2 ]
  [[ "$output" == *'requires a clean checkout'* ]]
  [ ! -e "$BATS_TEST_TMPDIR/result.json" ]
}

@test "explicit commit rejects untracked files before running validation" {
  touch "$fixture/untracked"
  run bash "$fixture/scripts/validate-release.sh" --commit "$revision" --results "$BATS_TEST_TMPDIR/result.json"
  [ "$status" -eq 2 ]
  [[ "$output" == *'requires a clean checkout'* ]]
  [ ! -e "$BATS_TEST_TMPDIR/result.json" ]
}
