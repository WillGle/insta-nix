#!/usr/bin/env bash
# Called only after the service verifies the mounted Vault device.
set -euo pipefail
[[ $# -eq 2 && "$1" = /* && "$2" =~ ^[a-z_][a-z0-9_-]*$ ]] || exit 2
vault="$1"
user="$2"
uid="$(id -u "$user")"
owner="$(stat -c %u -- "$vault")"
permissions="$(stat -c %a -- "$vault")"
[[ -d "$vault" && ! -L "$vault" && "$permissions" =~ ^[0-7]{3,4}$ ]] || exit 1
[[ "$owner" = 0 || "$owner" = "$uid" ]] || exit 1
(( (8#$permissions & 022) == 0 )) || exit 1
for name in data lmstudio-models; do
  dir="$vault/$name"
  # Existing directories belong to the owner: never change their mode or owner.
  [[ ! -L "$dir" ]] || exit 1
  if [[ -e "$dir" ]]; then
    [[ -d "$dir" ]] || exit 1
    continue
  fi
  if [[ "$owner" = 0 ]]; then
    # Only root can replace entries in this parent, whose mode was checked.
    install -m 0750 -o "$user" -g users -d -- "$dir"
  else
    # The owner controls this parent; create as that user to avoid a privileged
    # chown of an entry that the user could replace concurrently.
    runuser -u "$user" -g users -- mkdir -m 0750 -- "$dir"
  fi
done
