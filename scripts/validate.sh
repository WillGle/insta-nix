#!/usr/bin/env bash
# Run the repository's minimum validation gate.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

git -C "$repo_root" diff --check
git -C "$repo_root" diff --cached --check
nix flake check --keep-going --no-update-lock-file --no-write-lock-file "$repo_root"

printf 'validation passed\n'
