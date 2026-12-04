{ pkgs, components }:
# Aggregate lifecycle gate. Building this realizes each component VM, so a
# success means every listed disposable-VM scenario actually executed; this is
# not the lighter `nix flake check` evaluation-only path.
pkgs.runCommand "lifecycle-e2e"
  {
    nativeBuildInputs = components;
  }
  ''
    mkdir -p "$out"
    {
      printf '%s\n' 'Insta-Nix lifecycle aggregate evidence'
      printf '%s\n' 'executed component VM tests:'
      for component in ${toString components}; do
        printf '  %s\n' "$component"
      done
      printf '%s\n' 'limits: synthetic fixture data/keys; physical acceptance NOT RUN;'
      printf '%s\n' 'the actual recovery ISO is booted separately by tests/recovery-iso-test.sh.'
    } > "$out/evidence"
  ''
