#!/usr/bin/env bash
# Fast development gate. It checks the diff, formats and lints changed Nix
# files, and evaluates every host configuration without building the release
# gate. Full validation remains scripts/validate.sh; release validation remains
# scripts/validate-release.sh.
#
# `nix flake check --no-build` is available with --full, but it evaluates every
# package and VM output and takes over a minute on the laptop. The default path
# keeps the edit/test loop below roughly twenty seconds.
set -euo pipefail

full=false
case "${1:-}" in
  --full) full=true ;;
  '') ;;
  -h | --help)
    printf 'Usage: validate-fast.sh [--full]\n'
    exit 0
    ;;
  *)
    printf 'validate-fast.sh: unknown argument: %s\n' "$1" >&2
    exit 2
    ;;
esac

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd -- "$repo_root"

git diff --check
git diff --cached --check

mapfile -t changed_nix < <(
  {
    git diff --name-only --diff-filter=ACM -- '*.nix'
    git diff --cached --name-only --diff-filter=ACM -- '*.nix'
  } | sort -u
)
if ((${#changed_nix[@]})); then
  nix fmt -- --check "${changed_nix[@]}"
  if command -v statix >/dev/null 2>&1; then
    for file in "${changed_nix[@]}"; do
      statix check "$file"
    done
  fi
  if command -v deadnix >/dev/null 2>&1; then
    deadnix --fail "${changed_nix[@]}"
  fi
fi

nix eval --raw \
  "git+file://$repo_root#nixosConfigurations.laptop.config.system.build.toplevel.drvPath" \
  >/dev/null

for host in laptop-base minimal workspace personal; do
  nix eval --raw \
    "git+file://$repo_root#nixosConfigurations.$host.config.system.build.toplevel.drvPath" \
    >/dev/null
done

if [[ "$full" == true ]]; then
  nix flake check --no-build --keep-going \
    --no-update-lock-file --no-write-lock-file "git+file://$repo_root"
fi

printf 'fast validation passed\n'
