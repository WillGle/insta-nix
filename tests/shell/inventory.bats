#!/usr/bin/env bats

setup() {
  MOCKBIN="$BATS_TEST_TMPDIR/bin"
  STAGE="$BATS_TEST_TMPDIR/stage"
  mkdir -p "$MOCKBIN" "$STAGE"
  PATH="$MOCKBIN:$PATH"
  export PATH

  cat > "$MOCKBIN/lsblk" <<'MOCK_EOF'
#!/bin/sh
args="$*"
case "$args" in
  *TYPE*) echo disk ;;
  *PKNAME*) echo vdx ;;
  *NAME*) echo vdx ;;
  *SERIAL*) echo TEST-SERIAL ;;
  *RO*) echo 0 ;;
  *MAJ:MIN*) echo 253:0 ;;
  *SIZE*) echo 1073741824 ;;
  *UUID*) echo test-uuid ;;
esac
exit 0
MOCK_EOF

  cat > "$MOCKBIN/findmnt" <<'MOCK_EOF'
#!/bin/sh
args="$*"
case "$args" in
  *mountpoint\ /\ *) echo /dev/null ;;
  *mountpoint\ /) echo /dev/null ;;
  *mountpoint\ /\ --*) echo /dev/null ;;
  *SOURCE,MAJ:MIN*|*SOURCE,MAJ:MIN\ *|*SOURCE\ MAJ:MIN*) echo /dev/null 0:1 ;;
  *FSTYPE*) echo ext4 ;;
  *) : ;;
esac
exit 0
MOCK_EOF

  chmod +x "$MOCKBIN/lsblk" "$MOCKBIN/findmnt"
  INVENTORY_SH="$REPO_ROOT/install/inventory.sh"
  export INVENTORY_SH
}

@test "target aliases and non-whole-disk forms are rejected" {
  run bash "$REPO_ROOT/install/preflight.sh" /dev/nvme0n1 TEST-SERIAL
  [ "$status" -eq 1 ]
  [[ "$output" == *"/dev/disk/by-id/"* ]]
}

@test "current Live media ancestry rejects the current root disk" {
  run bash "$INVENTORY_SH" check-live-ancestry /dev/null
  [ "$status" -eq 1 ]
  [[ "$output" == *"current Live media"* ]]
}

@test "bundle staging on the OS target is rejected" {
  run bash "$INVENTORY_SH" check-staging "" "$STAGE" /dev/null
  [ "$status" -eq 1 ]
}

@test "target mismatch after preflight prevents partition mutation" {
  local provision="$REPO_ROOT/install/provision-disk.sh"
  local mock="$MOCKBIN"
  printf '0\n' > "$BATS_TEST_TMPDIR/check-count"

  printf '#!/bin/sh\nprintf /dev/null\n' > "$mock/realpath"
  printf '#!/bin/sh\nexit 0\n' > "$mock/flock"
  printf '#!/bin/sh\nexit 0\n' > "$mock/findmnt"
  printf '#!/bin/sh\nprintf called > "$BATS_TEST_TMPDIR/sfdisk-called"\nexit 0\n' > "$mock/sfdisk"
  printf '#!/bin/sh\nexit 0\n' > "$mock/mkfs.fat"
  printf '#!/bin/sh\nexit 0\n' > "$mock/mkfs.ext4"
  printf '#!/bin/sh\nexit 0\n' > "$mock/udevadm"

  cat > "$mock/inventory.sh" <<'MOCK_EOF'
#!/bin/sh
mode=$1
if [ "$mode" = check-disk ]; then
  n=$(cat "$BATS_TEST_TMPDIR/check-count")
  n=$((n + 1))
  printf '%s\n' "$n" > "$BATS_TEST_TMPDIR/check-count"
  [ "$n" -lt 2 ] || exit 1
fi
exit 0
MOCK_EOF

  chmod +x "$mock/realpath" "$mock/flock" "$mock/findmnt" "$mock/sfdisk" \
    "$mock/mkfs.fat" "$mock/mkfs.ext4" "$mock/udevadm" "$mock/inventory.sh"

  run env INSTA_NIX_INVENTORY_SCRIPT="$mock/inventory.sh" \
    bash "$provision" /dev/disk/by-id/test-os TEST-SERIAL '' \
    /dev/disk/by-uuid/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa \
    /dev/disk/by-uuid/AAAA-AAAA <<< 'ERASE TEST-SERIAL'
  [ "$status" -eq 1 ]
  [ ! -e "$BATS_TEST_TMPDIR/sfdisk-called" ]
}
