#!/usr/bin/env bats

@test "candidate preparation skips unchanged inputs and stops on update or validation failure" {
  mkdir -p "$BATS_TEST_TMPDIR/repo/scripts" "$BATS_TEST_TMPDIR/bin" "$BATS_TEST_TMPDIR/output"
  cd "$BATS_TEST_TMPDIR/repo"
  git init -q
  git config user.name fixture
  git config user.email fixture@example.invalid
  cp "$REPO_ROOT/flake.lock" flake.lock
  chmod u+w flake.lock
  cp "$REPO_ROOT/scripts/check-update-candidate.py" scripts/
  cat > scripts/validate.sh <<'EOF'
#!/usr/bin/env bash
echo invoked >> "$FIXTURE_LOG"
if [[ "$CASE" == changed_during_validation ]]; then echo changed >> flake.lock; fi
[[ "$CASE" != failed_build ]]
EOF
  sed -i "1c#!$(command -v bash)" scripts/validate.sh
  chmod +x scripts/validate.sh
  git add flake.lock scripts
  git commit -qm fixture
  cat > "$BATS_TEST_TMPDIR/bin/nix" <<'EOF'
#!/usr/bin/env bash
[[ "$CASE" != failed_update ]] || exit 7
if [[ "$CASE" == failed_build || "$CASE" == changed_during_validation || "$CASE" == success ]]; then
  python3 -c 'import json; p="flake.lock"; d=json.load(open(p)); d["nodes"]["nixpkgs"]["locked"]["rev"]="b"*40; open(p,"w").write(json.dumps(d))'
fi
EOF
  sed -i "1c#!$(command -v bash)" "$BATS_TEST_TMPDIR/bin/nix"
  chmod +x "$BATS_TEST_TMPDIR/bin/nix"
  for case_name in no_change failed_update failed_build changed_during_validation success; do
    git show HEAD:flake.lock > flake.lock
    run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" CASE="$case_name" FIXTURE_LOG="$BATS_TEST_TMPDIR/validation-log" \
      bash "$REPO_ROOT/scripts/prepare-update-candidate.sh" nixpkgs \
      "$BATS_TEST_TMPDIR/output/$case_name.old" "$BATS_TEST_TMPDIR/output/$case_name.json"
    if [ "$case_name" = no_change ]; then
      [ "$status" -eq 0 ]
      [ ! -e "$BATS_TEST_TMPDIR/validation-log" ]
    elif [ "$case_name" = success ]; then
      [ "$status" -eq 0 ]
      python3 -c 'import json,sys; assert json.load(open(sys.argv[1]))["changed"]' "$BATS_TEST_TMPDIR/output/success.json"
    else
      [ "$status" -ne 0 ]
    fi
  done
  [ "$(wc -l < "$BATS_TEST_TMPDIR/validation-log")" -eq 3 ]
}

@test "candidate preparation rejects dangling evidence symlinks" {
  mkdir -p "$BATS_TEST_TMPDIR/repo"
  cd "$BATS_TEST_TMPDIR/repo"
  : > flake.lock
  ln -s "$BATS_TEST_TMPDIR/unintended" "$BATS_TEST_TMPDIR/old-link"
  run bash "$REPO_ROOT/scripts/prepare-update-candidate.sh" nixpkgs "$BATS_TEST_TMPDIR/old-link" "$BATS_TEST_TMPDIR/new-result"
  [ "$status" -ne 0 ]
  [ ! -e "$BATS_TEST_TMPDIR/unintended" ]
}
