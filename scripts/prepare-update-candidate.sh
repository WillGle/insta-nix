#!/usr/bin/env bash
set -euo pipefail

[[ $# -eq 3 ]] || { echo 'usage: prepare-update-candidate.sh INPUT OLD_LOCK RESULT_JSON' >&2; exit 2; }
input="$1"
old_lock="$2"
result="$3"
case "$input" in nixpkgs|nixpkgs-unstable|home-manager|rofi-hub) ;; *) exit 2 ;; esac
[[ -f flake.lock && ! -e "$old_lock" && ! -L "$old_lock" && ! -e "$result" && ! -L "$result" ]] || { echo 'unsafe candidate paths' >&2; exit 1; }
[[ -z "$(git status --porcelain)" ]] || { echo 'candidate checkout must be clean' >&2; exit 1; }
cp -- flake.lock "$old_lock"
nix flake lock --update-input "$input"
[[ "$(git diff --name-only)" == flake.lock || -z "$(git diff --name-only)" ]]
python3 "$(dirname -- "${BASH_SOURCE[0]}")/check-update-candidate.py" "$input" "$old_lock" flake.lock > "$result"
if python3 - "$result" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as stream:
    changed = json.load(stream)["changed"]
raise SystemExit(0 if changed else 1)
PY
then
  candidate_sha="$(sha256sum flake.lock)"
  candidate_sha="${candidate_sha%% *}"
  ./scripts/validate.sh
  after_sha="$(sha256sum flake.lock)"
  [[ "${after_sha%% *}" == "$candidate_sha" && "$(git diff --name-only)" == flake.lock \
     && -z "$(git diff --cached --name-only)" && -z "$(git ls-files --others --exclude-standard)" ]] || {
    echo 'candidate changed during validation' >&2
    exit 1
  }
fi
