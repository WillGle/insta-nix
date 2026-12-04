#!/usr/bin/env bats

@test "bootstrap menu requires a terminal and never prepares an unselected disk" {
  run bash "$REPO_ROOT/install.sh" --menu </dev/null
  [ "$status" -eq 2 ]
  [[ "$output" == *"requires an interactive terminal"* ]]

  run bash -c 'printf "3\n5\n0\n" | SHELL="$(command -v bash)" script -q -e -c "bash \"$1\" --menu" /dev/null' _ "$REPO_ROOT/install.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Verify the release files before choosing a disk"* ]]
  [[ "$output" == *"Select a release and trusted digest first"* ]]

  bundle="$BATS_TEST_TMPDIR/bundle"
  mkdir "$bundle"
  printf 'fixture\n' > "$bundle/release"
  printf '{"fixture":true}\n' > "$bundle/inventory.json"
  (cd "$bundle" && sha256sum release inventory.json > SHA256SUMS)
  digest="$(sha256sum "$bundle/SHA256SUMS")"
  digest="${digest%% *}"
  printf 'tampered\n' >> "$bundle/inventory.json"
  run bash "$REPO_ROOT/install.sh" "$bundle" "$digest" --preflight /dev/disk/by-id/fixture fixture
  [ "$status" -ne 0 ]
  [[ "$output" == *"release inventory checksum mismatch"* ]]

  incomplete="$BATS_TEST_TMPDIR/incomplete"
  mkdir "$incomplete"
  printf 'fixture\n' > "$incomplete/release"
  (cd "$incomplete" && sha256sum release > SHA256SUMS)
  digest="$(sha256sum "$incomplete/SHA256SUMS")"
  digest="${digest%% *}"
  run bash "$REPO_ROOT/install.sh" "$incomplete" "$digest" --check-bundle
  [ "$status" -ne 0 ]
  [[ "$output" == *"release manifest is missing closure.nar"* ]]

  race="$BATS_TEST_TMPDIR/race"
  mkdir "$race" "$BATS_TEST_TMPDIR/mock-bin"
  printf 'original\n' > "$race/closure.nar"
  printf 'source\n' > "$race/source.bundle"
  printf 'release\n' > "$race/release"
  (cd "$race" && sha256sum closure.nar source.bundle release > SHA256SUMS)
  digest="$(sha256sum "$race/SHA256SUMS")"
  digest="${digest%% *}"
  real_sha="$(command -v sha256sum)"
  cat > "$BATS_TEST_TMPDIR/mock-bin/sha256sum" <<'EOF'
#!/usr/bin/env bash
if [[ $# -eq 0 && ! -e "$MOCK_MARK" ]]; then
  result="$("$REAL_SHA")"
  : > "$MOCK_MARK"
  printf 'tampered\n' >> "$SWAP_DIR/closure.nar"
  (cd "$SWAP_DIR" && "$REAL_SHA" closure.nar source.bundle release > SHA256SUMS)
  printf '%s\n' "$result"
else
  exec "$REAL_SHA" "$@"
fi
EOF
  sed -i "1c#!$(command -v bash)" "$BATS_TEST_TMPDIR/mock-bin/sha256sum"
  chmod +x "$BATS_TEST_TMPDIR/mock-bin/sha256sum"
  run env PATH="$BATS_TEST_TMPDIR/mock-bin:$PATH" REAL_SHA="$real_sha" SWAP_DIR="$race" \
    MOCK_MARK="$BATS_TEST_TMPDIR/swapped" bash "$REPO_ROOT/install.sh" "$race" "$digest" --check-bundle
  [ "$status" -ne 0 ]
  [[ "$output" == *"closure.nar: FAILED"* ]]
}
