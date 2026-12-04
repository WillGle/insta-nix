#!/usr/bin/env bats

@test "candidate PR creation skips duplicates and rejects permission or base failures" {
  mkdir "$BATS_TEST_TMPDIR/bin" "$BATS_TEST_TMPDIR/repo"
  cd "$BATS_TEST_TMPDIR/repo"
  git init -q
  git config user.name fixture
  git config user.email fixture@example.invalid
  cp "$REPO_ROOT/flake.lock" flake.lock
  chmod u+w flake.lock
  old_revision="$(python3 -c 'import json; print(json.load(open("flake.lock"))["nodes"]["nixpkgs"]["locked"]["rev"])')"
  git add flake.lock
  git commit -qm fixture
  base="$(git rev-parse HEAD)"
  new_revision=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
  python3 -c 'import json; p="flake.lock"; d=json.load(open(p)); d["nodes"]["nixpkgs"]["locked"]["rev"]="b"*40; open(p,"w").write(json.dumps(d))'
  cat > "$BATS_TEST_TMPDIR/bin/gh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${GH_LOG:-/dev/null}"
if [[ "$1 $2" == "pr list" ]]; then
  [[ "$CASE" != permission ]] || { echo 'HTTP 403' >&2; exit 1; }
  [[ "$CASE" != duplicate ]] || { echo 1; exit 0; }
  echo 0
elif [[ "$1" == api && "$2" == */heads/main ]]; then
  [[ "$CASE" != stale ]] || { printf '%040d\n' 0; exit 0; }
  printf '%s\n' "$BASE_REVISION"
elif [[ "$1" == api && "$2" == */heads/dependency-update/* && "$CASE" == conflict ]]; then
  echo 'refs/heads/dependency-update/nixpkgs'
elif [[ "$1" == api && "$2" == */heads/dependency-update/* && "$CASE" == dry_run ]]; then
  echo 'HTTP 404' >&2
  exit 1
else
  echo 'HTTP 403' >&2
  exit 1
fi
EOF
  sed -i "1c#!$(command -v bash)" "$BATS_TEST_TMPDIR/bin/gh"
  chmod +x "$BATS_TEST_TMPDIR/bin/gh"
  for case_name in duplicate permission stale conflict dry_run; do
    run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" GH_TOKEN=fixture SELECTED_INPUT=nixpkgs \
      OLD_REVISION="$old_revision" NEW_REVISION="$new_revision" \
      BASE_REVISION="$base" REPOSITORY=fixture/repo RUNNER_TEMP="$BATS_TEST_TMPDIR" CASE="$case_name" \
      GH_LOG="$BATS_TEST_TMPDIR/gh-$case_name.log" \
      bash "$REPO_ROOT/scripts/create-update-pr.sh" --dry-run
    if [ "$case_name" = duplicate ]; then
      [ "$status" -eq 0 ]
      [[ "$output" == *"already exists"* ]]
    elif [ "$case_name" = conflict ]; then
      [ "$status" -eq 0 ]
      [[ "$output" == *"Candidate branch exists; skipping"* ]]
      [[ "$output" != *"Dry run: would create"* ]]
      ! grep -q '^pr create' "$BATS_TEST_TMPDIR/gh-$case_name.log"
    elif [ "$case_name" = dry_run ]; then
      [ "$status" -eq 0 ]
      [[ "$output" == *"Dry run: would create"* ]]
    else
      [ "$status" -ne 0 ]
    fi
    [ "$(git branch --show-current)" != "dependency-update/nixpkgs" ]
  done
  touch unrelated
  run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" GH_TOKEN=fixture SELECTED_INPUT=nixpkgs \
    OLD_REVISION="$old_revision" NEW_REVISION="$new_revision" \
    BASE_REVISION="$base" REPOSITORY=fixture/repo RUNNER_TEMP="$BATS_TEST_TMPDIR" CASE=dry_run \
    bash "$REPO_ROOT/scripts/create-update-pr.sh" --dry-run
  [ "$status" -ne 0 ]
  rm unrelated
  run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" GH_TOKEN=fixture SELECTED_INPUT=nixpkgs \
    OLD_REVISION="$old_revision" NEW_REVISION=cccccccccccccccccccccccccccccccccccccccc \
    BASE_REVISION="$base" REPOSITORY=fixture/repo RUNNER_TEMP="$BATS_TEST_TMPDIR" CASE=dry_run \
    bash "$REPO_ROOT/scripts/create-update-pr.sh" --dry-run
  [ "$status" -ne 0 ]
  [[ "$output" == *"candidate revisions do not match"* ]]
  [ "$(git branch --show-current)" != "dependency-update/nixpkgs" ]
}
