#!/usr/bin/env bash
# Disposable UEFI ISO test. All disk images and SSH keys are temporary fixtures.
set -euo pipefail
repo="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
work="$(mktemp -d /tmp/insta-nix-d03.XXXXXX)"
pid=""
cleanup() {
  if [[ -n "$pid" ]]; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi
  case "$work" in
    /tmp/insta-nix-d03.*)
      # Extracted ISO/store directories can be read-only.
      chmod -R u+rwX -- "$work"
      rm -rf -- "$work"
      ;;
  esac
}
trap cleanup EXIT
for tool in git tar nix ssh ssh-keygen sha256sum timeout python3; do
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
"$iso_tools/bin/xorriso" -osirrox on -indev "$iso" -extract / "$work/iso-content" >"$work/extract.log" 2>&1
if grep -arFl -- "$marker" "$work/iso-content" >"$work/marker-hits"; then
  echo 'synthetic secret marker found in ISO files' >&2; exit 1
fi
mapfile -t squashfs < <(find "$work/iso-content" -type f \( -name '*.squashfs' -o -name '*.sfs' \))
[[ ${#squashfs[@]} -gt 0 ]] || { echo 'ISO squashfs not found' >&2; exit 1; }
for image in "${squashfs[@]}"; do
  mkdir -p "$work/squashfs"
  "$iso_tools/bin/unsquashfs" -f -d "$work/squashfs" "$image" >"$work/unsquashfs.log" 2>&1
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

truncate -s 16M "$work/sentinel.img"
printf 'SENTINEL-NO-MUTATE\n' | dd of="$work/sentinel.img" conv=notrunc status=none
sentinel="$(sha256sum "$work/sentinel.img" | cut -d' ' -f1)"
port="${D03_TEST_SSH_PORT:-2242}"
[[ "$port" =~ ^[0-9]+$ ]] && ((port >= 1024 && port <= 65535)) || { echo 'invalid test port' >&2; exit 2; }
ssh_options=(-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=3 -o BatchMode=yes -p "$port")
boot() {
  local name="$1" network="$2"
  cp "$ovmf/FV/OVMF_VARS.fd" "$work/$name-vars.fd"
  chmod u+w "$work/$name-vars.fd"
  local network_args=(-nic none)
  if [[ "$network" == yes ]]; then
    network_args=(-nic "user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:$port-:22")
  fi
  # Select the ISO explicitly in both boots; do not depend on firmware boot
  # enumeration changing when the NIC is removed.
  "$qemu_store/bin/qemu-system-x86_64" -machine q35,accel=kvm:tcg -m 2048 -display none -no-reboot -boot order=d \
    -drive "if=pflash,format=raw,readonly=on,file=$ovmf/FV/OVMF_CODE.fd" \
    -drive "if=pflash,format=raw,file=$work/$name-vars.fd" \
    -cdrom "$iso" -drive "file=$work/sentinel.img,format=raw,if=virtio" \
    "${network_args[@]}" -serial "file:$work/$name.log" -monitor none \
    -qmp "unix:$work/$name-qmp.sock,server=on,wait=off" &
  pid=$!
}
stop_vm() { kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; pid=""; }
check_sentinel() {
  [[ "$(sha256sum "$work/sentinel.img" | cut -d' ' -f1)" == "$sentinel" ]] || {
    echo 'sentinel disk changed' >&2; exit 1;
  }
}
boot network yes
ready=0
for _ in $(seq 1 180); do
  kill -0 "$pid" 2>/dev/null || { echo 'network VM exited before SSH was ready' >&2; cat "$work/network.log" >&2; exit 1; }
  if ssh "${ssh_options[@]}" -i "$work/authorized" recovery@127.0.0.1 true 2>/dev/null; then ready=1; break; fi
  sleep 2
done
[[ "$ready" == 1 ]] || { echo 'authorized SSH timed out' >&2; tail -80 "$work/network.log" >&2; exit 1; }
if ssh "${ssh_options[@]}" -i "$work/unauthorized" recovery@127.0.0.1 true 2>/dev/null; then echo 'unauthorized key accepted' >&2; exit 1; fi
if ssh "${ssh_options[@]}" -i "$work/authorized" root@127.0.0.1 true 2>/dev/null; then echo 'root SSH accepted' >&2; exit 1; fi
# A failed batch-mode password attempt alone does not establish server policy.
# Inspect the methods offered by the running server after a none-auth request.
if ssh "${ssh_options[@]}" -v -o PreferredAuthentications=none -o PubkeyAuthentication=no recovery@127.0.0.1 true 2>"$work/auth-methods.log"; then
  echo 'unauthenticated SSH accepted' >&2; exit 1
fi
if ! grep -Eq 'Authentications that can continue: publickey[[:space:]]*$' "$work/auth-methods.log"; then
  echo 'server did not exclusively advertise publickey authentication' >&2; exit 1
fi
ssh "${ssh_options[@]}" -i "$work/authorized" recovery@127.0.0.1 'bash -s' <<'REMOTE'
set -euo pipefail
for tool in git restic realpath lsblk findmnt sfdisk mkfs.ext4 mkfs.fat nvme smartctl jq python3 nixos-install nixos-generate-config recovery-doctor recovery-preflight; do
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
# Preflight must reject incomplete input without attempting a disk operation.
if recovery-preflight >/dev/null 2>&1; then echo 'preflight accepted missing disk identity' >&2; exit 1; fi
REMOTE
printf 'PASS network SSH authorization, rejected credentials, tools and preflight\n'
stop_vm
check_sentinel
boot offline no
ready=0
for _ in $(seq 1 180); do
  kill -0 "$pid" 2>/dev/null || { echo 'offline VM exited before login' >&2; cat "$work/offline.log" >&2; exit 1; }
  if grep -q 'login:' "$work/offline.log" 2>/dev/null; then ready=1; break; fi
  sleep 2
done
if [[ "$ready" != 1 ]]; then
  echo 'offline boot did not reach login' >&2
  tail -80 "$work/offline.log" >&2
  # Distinguish a running firmware guest from a paused or stopped VM.
  python3 - "$work/offline-qmp.sock" <<'PY' >&2 || true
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
    print('offline QEMU status:', json.loads(stream.readline()))
PY
  stop_vm
  check_sentinel
  echo 'offline sentinel remained unchanged despite failed boot' >&2
  exit 1
fi
stop_vm
check_sentinel
printf 'PASS offline boot reached login and sentinel remained unchanged\n'
