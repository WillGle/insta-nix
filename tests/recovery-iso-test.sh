#!/usr/bin/env bash
# Disposable UEFI ISO test. All disk images and SSH keys are temporary fixtures.
set -euo pipefail
repo="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
work_parent="$(realpath -e -- "${TMPDIR:-/tmp}")"
work="$(mktemp -d "$work_parent/insta-nix-d03.XXXXXX")"
pid=""
cleanup() {
  if [[ -n "$pid" ]]; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi
  case "$work" in
    "$work_parent"/insta-nix-d03.*)
      # Extracted ISO/store directories can be read-only.
      chmod -R u+rwX -- "$work"
      rm -rf -- "$work"
      ;;
  esac
}
trap cleanup EXIT
for tool in git tar nix ssh ssh-keygen sha256sum timeout python3 realpath; do
  command -v "$tool" >/dev/null || { printf 'missing command: %s\n' "$tool" >&2; exit 1; }
done

# Copy tracked working-tree files, including staged additions; no Git metadata,
# unrelated untracked files, private keys, or runtime fixture directories.
mkdir -p "$work/source"
git -C "$repo" ls-files --cached -z | tar -C "$repo" --null -T - -cf - | tar -C "$work/source" -xf -
ssh-keygen -q -t ed25519 -N '' -f "$work/authorized"
ssh-keygen -q -t ed25519 -N '' -f "$work/unauthorized"
# This is a temporary source tree used solely by the test ISO. Only the public
# key enters the build; private keys remain outside source and the Nix store.
python3 - "$work/source" "$work/authorized.pub" <<'PY'
import json
import pathlib
import sys
source, public = map(pathlib.Path, sys.argv[1:])
key = public.read_text().strip()
(source / 'hosts/laptop/ssh-keys.nix').write_text('[ ' + json.dumps(key) + ' ]\n')
profile = source / 'profiles/recovery-iso.nix'
text = profile.read_text()
pos = text.rfind('}')
if pos < 0:
    raise SystemExit('invalid recovery profile')
profile.write_text(text[:pos] + '  boot.kernelParams = [ "console=ttyS0,115200n8" ];\n' + text[pos:])
PY
source_ref="path:$work/source"
common=(--no-link --no-update-lock-file --no-write-lock-file --print-out-paths)
iso_store="$(nix build "${common[@]}" "$source_ref#nixosConfigurations.recovery-iso.config.system.build.isoImage")"
qemu_store="$(nix build "${common[@]}" "$source_ref#recovery-test-qemu")"
ovmf="$(nix build "${common[@]}" "$source_ref#recovery-test-ovmf")"
iso_tools="$(nix build "${common[@]}" "$source_ref#recovery-test-iso-tools")"
mapfile -t isos < <(find "$iso_store" -type f -name '*.iso')
[[ ${#isos[@]} == 1 ]] || { echo 'expected exactly one ISO' >&2; exit 1; }
iso="${isos[0]}"
printf 'fixture ISO sha256: '
sha256sum "$iso"

# Search both ISO files and the expanded squashfs; raw ISO scanning alone
# cannot inspect compressed store contents. The marker is synthetic.
marker='SYNTHETIC-SECRET-MARKER-D03-DO-NOT-SHIP'
mkdir -p "$work/iso-content"
if ! "$iso_tools/bin/xorriso" -osirrox on -indev "$iso" -extract / "$work/iso-content" >"$work/extract.log" 2>&1; then
  tail -40 "$work/extract.log" >&2
  exit 1
fi
if grep -arFl -- "$marker" "$work/iso-content" >"$work/marker-hits"; then
  echo 'synthetic secret marker found in ISO files' >&2; exit 1
fi
mapfile -t squashfs < <(find "$work/iso-content" -type f \( -name '*.squashfs' -o -name '*.sfs' \))
[[ ${#squashfs[@]} -gt 0 ]] || { echo 'ISO squashfs not found' >&2; exit 1; }
for image in "${squashfs[@]}"; do
  mkdir -p "$work/squashfs"
  if ! "$iso_tools/bin/unsquashfs" -f -d "$work/squashfs" "$image" >"$work/unsquashfs.log" 2>&1; then
    tail -40 "$work/unsquashfs.log" >&2
    exit 1
  fi
  if grep -arFl -- "$marker" "$work/squashfs" >"$work/marker-hits"; then
    echo 'synthetic secret marker found in squashfs' >&2; exit 1
  fi
done
printf 'PASS synthetic marker absent from extracted ISO and squashfs\n'
# The extracted fixture can occupy several GiB of tmpfs. Release it before
# booting QEMU; neither tree is needed after the scan. Both paths are inside
# the unique temporary directory created by this script.
chmod -R u+rwX -- "$work/iso-content" "$work/squashfs"
rm -rf -- "$work/iso-content" "$work/squashfs"

# Both disks are new disposable image files in the unique test work directory.
# The OS image is blank; the separate Vault image contains a sentinel. Their
# distinct virtio serials expose stable by-id identities inside the guest.
os_serial='F02-OS-DISK'
vault_serial='F02-VAULT-DISK'
truncate -s 64M "$work/os.img"
truncate -s 16M "$work/vault.img"
printf 'F02-VAULT-SENTINEL-NO-MUTATE\n' | dd of="$work/vault.img" conv=notrunc status=none
os_hash="$(sha256sum "$work/os.img" | cut -d' ' -f1)"
vault_hash="$(sha256sum "$work/vault.img" | cut -d' ' -f1)"
printf 'fixture blank OS image sha256: %s\n' "$os_hash"
printf 'fixture Vault sentinel sha256: %s\n' "$vault_hash"

port="${D03_TEST_SSH_PORT:-2242}"
[[ "$port" =~ ^[0-9]+$ ]] && ((port >= 1024 && port <= 65535)) || { echo 'invalid test port' >&2; exit 2; }
ssh_options=(-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=3 -o BatchMode=yes -p "$port")
boot() {
  local name="$1" network="$2" order="$3"
  cp "$ovmf/FV/OVMF_VARS.fd" "$work/$name-vars.fd"
  chmod u+w "$work/$name-vars.fd"
  local network_args=(-nic none)
  if [[ "$network" == yes ]]; then
    network_args=(-nic "user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:$port-:22")
  fi
  local -a os_drive=(
    -drive "if=none,id=f02-os,file=$work/os.img,format=raw"
    -device "virtio-blk-pci,drive=f02-os,serial=$os_serial"
  )
  local -a vault_drive=(
    -drive "if=none,id=f02-vault,file=$work/vault.img,format=raw"
    -device "virtio-blk-pci,drive=f02-vault,serial=$vault_serial"
  )
  local -a disk_args
  case "$order" in
    os-first) disk_args=("${os_drive[@]}" "${vault_drive[@]}") ;;
    vault-first) disk_args=("${vault_drive[@]}" "${os_drive[@]}") ;;
    *) echo "invalid attachment order: $order" >&2; exit 1 ;;
  esac
  # Select the ISO explicitly in both boots; do not depend on firmware boot
  # enumeration changing when the NIC is removed. The two disposable virtio
  # disks are attached in the requested order and expose distinct serials.
  "$qemu_store/bin/qemu-system-x86_64" -machine q35,accel=kvm:tcg -m 2048 -display none -no-reboot -boot order=d \
    -drive "if=pflash,format=raw,readonly=on,file=$ovmf/FV/OVMF_CODE.fd" \
    -drive "if=pflash,format=raw,file=$work/$name-vars.fd" \
    -cdrom "$iso" "${disk_args[@]}" \
    "${network_args[@]}" -serial "file:$work/$name.log" -monitor none \
    -qmp "unix:$work/$name-qmp.sock,server=on,wait=off" &
  pid=$!
}
stop_vm() { kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; pid=""; }
assert_disks_unchanged() {
  local context="$1" current
  current="$(sha256sum "$work/os.img" | cut -d' ' -f1)"
  [[ "$current" == "$os_hash" ]] || { echo "$context: blank OS image changed" >&2; exit 1; }
  current="$(sha256sum "$work/vault.img" | cut -d' ' -f1)"
  [[ "$current" == "$vault_hash" ]] || { echo "$context: Vault sentinel disk changed" >&2; exit 1; }
}
check_disks() {
  local context="$1"
  assert_disks_unchanged "$context"
  printf 'PASS %s: blank OS image and Vault sentinel disk unchanged\n' "$context"
}
wait_for_ssh() {
  local name="$1" ready=0
  for _ in $(seq 1 180); do
    kill -0 "$pid" 2>/dev/null || { echo "$name VM exited before SSH was ready" >&2; cat "$work/$name.log" >&2; exit 1; }
    if ssh "${ssh_options[@]}" -i "$work/authorized" recovery@127.0.0.1 true 2>/dev/null; then ready=1; break; fi
    sleep 2
  done
  [[ "$ready" == 1 ]] || { echo "$name authorized SSH timed out" >&2; tail -80 "$work/$name.log" >&2; exit 1; }
  printf 'PASS %s: authorized recovery SSH accepted\n' "$name"
}
check_ssh_policy() {
  local name="$1"
  if ssh "${ssh_options[@]}" -i "$work/unauthorized" recovery@127.0.0.1 true 2>/dev/null; then
    echo "$name: unauthorized key accepted" >&2; exit 1
  fi
  printf 'PASS %s: unauthorized key rejected\n' "$name"
  if ssh "${ssh_options[@]}" -i "$work/authorized" root@127.0.0.1 true 2>/dev/null; then
    echo "$name: root SSH accepted" >&2; exit 1
  fi
  # A failed batch-mode password attempt alone does not establish server policy.
  # Inspect the methods offered by the running server after a none-auth request.
  if ssh "${ssh_options[@]}" -v -o PreferredAuthentications=none -o PubkeyAuthentication=no recovery@127.0.0.1 true 2>"$work/$name-auth-methods.log"; then
    echo "$name: unauthenticated SSH accepted" >&2; exit 1
  fi
  if ! grep -Eq 'Authentications that can continue: publickey[[:space:]]*$' "$work/$name-auth-methods.log"; then
    echo "$name: server did not exclusively advertise publickey authentication" >&2; exit 1
  fi
  printf 'PASS %s: root and unauthenticated SSH rejected, publickey only\n' "$name"
}
remote_checks() {
  local name="$1" order="$2"
  ssh "${ssh_options[@]}" -i "$work/authorized" recovery@127.0.0.1 "bash -s -- $order" <<'REMOTE'
set -euo pipefail
order="$1"
os_serial='F02-OS-DISK'
vault_serial='F02-VAULT-DISK'
os_link="/dev/disk/by-id/virtio-$os_serial"
vault_link="/dev/disk/by-id/virtio-$vault_serial"
case "$order" in
  os-first) expected_os=/dev/vda; expected_vault=/dev/vdb ;;
  vault-first) expected_os=/dev/vdb; expected_vault=/dev/vda ;;
  *) echo "invalid attachment order: $order" >&2; exit 1 ;;
esac
for _ in $(seq 1 20); do
  if [[ -b "$os_link" && -b "$vault_link" ]]; then break; fi
  sleep 1
done
[[ -b "$os_link" ]] || { echo "missing OS by-id device: $os_link" >&2; exit 1; }
[[ -b "$vault_link" ]] || { echo "missing Vault by-id device: $vault_link" >&2; exit 1; }
os_dev="$(realpath -e "$os_link")"
vault_dev="$(realpath -e "$vault_link")"
[[ "$os_dev" != "$vault_dev" ]] || { echo 'OS and Vault resolve to the same device' >&2; exit 1; }
[[ "$os_dev" == "$expected_os" ]] || { echo "OS disk attached as $os_dev, expected $expected_os" >&2; exit 1; }
[[ "$vault_dev" == "$expected_vault" ]] || { echo "Vault disk attached as $vault_dev, expected $expected_vault" >&2; exit 1; }
[[ "$(lsblk -dn -o SERIAL -- "$os_dev" | tr -d '[:space:]')" == "$os_serial" ]] || { echo "OS disk serial mismatch on $os_dev" >&2; exit 1; }
[[ "$(lsblk -dn -o SERIAL -- "$vault_dev" | tr -d '[:space:]')" == "$vault_serial" ]] || { echo "Vault disk serial mismatch on $vault_dev" >&2; exit 1; }
printf 'device identity (%s): OS %s -> %s; Vault %s -> %s\n' "$order" "$os_link" "$os_dev" "$vault_link" "$vault_dev"
for tool in git restic realpath lsblk findmnt sfdisk mkfs.ext4 mkfs.fat nvme smartctl jq python3 nixos-install nixos-generate-config recovery-doctor recovery-preflight insta-nix-bootstrap; do
  command -v "$tool" >/dev/null || { echo "missing $tool" >&2; exit 1; }
done
for path in /iso/install.sh /iso/install/preflight.sh /iso/install/inventory.sh /iso/lib/inventory.nix /iso/hosts/laptop/inventory.nix /iso/INSTALL.md; do
  test -f "$path" || { echo "missing $path" >&2; exit 1; }
done
test -f /iso/install/orchestrate.sh
test -f /iso/install/orchestration_status.py
test -f /iso/scripts/verify-release.sh
bash /iso/install/orchestrate.sh --dry-run >/dev/null
recovery-doctor --help >/dev/null
bootstrap_status=0
insta-nix-bootstrap </dev/null > /tmp/insta-nix-bootstrap-no-tty.log 2>&1 || bootstrap_status=$?
test "$bootstrap_status" -eq 2
grep -F 'bootstrap menu requires an interactive terminal' /tmp/insta-nix-bootstrap-no-tty.log
# Preflight must reject incomplete input without attempting a disk operation.
if recovery-preflight >/dev/null 2>&1; then echo 'preflight accepted missing disk identity' >&2; exit 1; fi
REMOTE
  printf 'PASS %s: both device identities, tools and preflight verified\n' "$name"
}
wait_for_login() {
  local name="$1" ready=0
  for _ in $(seq 1 180); do
    kill -0 "$pid" 2>/dev/null || { echo "$name VM exited before login" >&2; cat "$work/$name.log" >&2; exit 1; }
    if grep -q 'login:' "$work/$name.log" 2>/dev/null; then ready=1; break; fi
    sleep 2
  done
  if [[ "$ready" != 1 ]]; then
    echo "$name boot did not reach login" >&2
    tail -80 "$work/$name.log" >&2
    # Distinguish a running firmware guest from a paused or stopped VM.
    python3 - "$work/$name-qmp.sock" <<'PY' >&2 || true
import json
import socket
import sys
with socket.socket(socket.AF_UNIX) as connection:
    connection.settimeout(3)
    connection.connect(sys.argv[1])
    stream = connection.makefile('rwb', buffering=0)
    stream.readline()
    stream.write(b'{"execute":"qmp_capabilities"}\n')
    stream.readline()
    stream.write(b'{"execute":"query-status"}\n')
    print('QEMU status:', json.loads(stream.readline()))
PY
    stop_vm
    assert_disks_unchanged "$name failed boot"
    echo "$name: disk images remained unchanged despite failed boot" >&2
    exit 1
  fi
  printf 'PASS %s: offline boot reached login\n' "$name"
}

for order in os-first vault-first; do
  network_name="network-$order"
  boot "$network_name" yes "$order"
  wait_for_ssh "$network_name"
  check_ssh_policy "$network_name"
  remote_checks "$network_name" "$order"
  stop_vm
  check_disks "$order network boot"

  offline_name="offline-$order"
  boot "$offline_name" no "$order"
  wait_for_login "$offline_name"
  stop_vm
  check_disks "$order offline boot"
  printf 'PASS %s attachment order completed with authorized SSH, rejected unauthorized key, both device identities and unchanged disks\n' "$order"
done
printf 'PASS both recovery ISO attachment orders completed\n'
