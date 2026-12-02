#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."

status=0
./scripts/validate.sh || status=$?
nix build --keep-going --no-link --no-update-lock-file --no-write-lock-file \
  .#nixosConfigurations.laptop-base.config.system.build.toplevel \
  .#nixosConfigurations.laptop.config.system.build.toplevel \
  .#remote-install-storage-test .#remote-install-e2e || status=$?
# Continue smoke checks when the workstation closure was realized.

system="$(nix path-info --no-update-lock-file --no-write-lock-file \
  .#nixosConfigurations.laptop.config.system.build.toplevel)" || exit 1
export PATH="$system/sw/bin:$PATH"
with-nix-runtime python3 -c 'import ctypes; ctypes.CDLL("libstdc++.so.6")'
python3 -m pip --version
node --version
rustc --version

fixture="$(mktemp -d /dev/shm/insta-nix-check.XXXXXX)"
trap 'find "$fixture" -depth -delete' EXIT
printf 'int main() { return 0; }\n' > "$fixture/check.cpp"
# Executables can be built and linked in tmpfs even when it is mounted noexec.
g++ "$fixture/check.cpp" -o "$fixture/check"
mkdir "$fixture/repository"
printf 'test-password\n' > "$fixture/password"
printf 'backup sentinel\n' > "$fixture/data"
export RESTIC_REPOSITORY="$fixture/repository"
export RESTIC_PASSWORD_FILE="$fixture/password"
export RESTIC_CACHE_DIR="$fixture/cache"
restic init
bash install/data.sh backup "$fixture/data"
bash install/data.sh check
snapshot="$(restic snapshots --json | python3 -c 'import json, sys; print(json.load(sys.stdin)[0]["id"])')"
bash install/data.sh restore "$snapshot" "$fixture/restore"
cmp "$fixture/data" "$fixture/restore$fixture/data"
exit "$status"
