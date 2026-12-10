#!/usr/bin/env bats
setup() {
  cli="$REPO_ROOT/scripts/insta-nix"
  root="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$root/scripts" "$root/install"
  export INSTA_NIX_ROOT="$root"
  cat >"$root/scripts/doctor.sh" <<'MOCK'
printf '%s\n' "$*"
exit 7
MOCK
  cat >"$root/scripts/prepare-update-candidate.sh" <<'MOCK'
printf '%s\n' "$*" >"$INSTA_NIX_ROOT/update-called"
exit 11
MOCK
  cat >"$root/install/data.sh" <<'MOCK'
if [[ "$2" == --plan ]]; then
  exec bash "$REPO_ROOT/install/data.sh" "$@"
fi
printf '%s\n' "$*" >"$INSTA_NIX_ROOT/called"
exit 9
MOCK
  for script in scripts/validate.sh scripts/verify-release.sh; do
    cat >"$root/$script" <<'MOCK'
printf '%s: %s\n' "${0##*/}" "$*"
exit 10
MOCK
  done
  cat >"$root/install.sh" <<'MOCK'
printf '%s: %s\n' "${0##*/}" "$*"
exit 10
MOCK
  mkdir "$root/bin"
  printf '#!%s\n' "$(command -v bash)" >"$root/bin/flatpak-reconcile"
  cat >>"$root/bin/flatpak-reconcile" <<'MOCK'
printf '%s\n' "$*"
exit 13
MOCK
  chmod +x "$root/bin/flatpak-reconcile"
  export PATH="$root/bin:$PATH"
}
@test "CLI help, validation, read-only defaults and dispatch" {
  run bash "$cli" --help
  [ "$status" -eq 0 ]
  run bash "$cli" nonsense
  [ "$status" -eq 2 ]
  run bash "$cli" build
  [ "$status" -eq 2 ]
  run bash "$cli" status --json
  [ "$status" -eq 7 ]
  [ "$output" = --json ]
  run bash "$cli" backup /fixture
  [ "$status" -eq 0 ]
  [ ! -e "$root/called" ]
  run bash "$cli" backup --unknown
  [ "$status" -ne 0 ]
  run bash "$cli" restore latest /fixture
  [ "$status" -ne 0 ]
  run bash "$cli" restore 01234567 /fixture
  [ "$status" -eq 0 ]
  [ ! -e "$root/called" ]
  run bash "$cli" backup --apply /fixture
  [ "$status" -eq 9 ]
  [ "$(cat "$root/called")" = 'backup /fixture' ]
  run bash "$cli" update
  [ "$status" -eq 0 ]
  [ ! -e "$root/update-called" ]
  run bash "$cli" update --apply main /tmp/old /tmp/result
  [ "$status" -eq 2 ]
  run bash "$cli" update --apply nixpkgs /tmp/old /tmp/result
  [ "$status" -eq 11 ]
  [ "$(cat "$root/update-called")" = 'nixpkgs /tmp/old /tmp/result' ]
  run bash "$cli" check
  [ "$status" -eq 10 ]
  [ "$output" = 'validate.sh: ' ]
  run bash "$cli" release --help
  [ "$status" -eq 10 ]
  [ "$output" = 'verify-release.sh: --help' ]
  run bash "$cli" install
  [ "$status" -eq 10 ]
  [ "$output" = 'install.sh: --menu' ]
  run bash "$cli" install --apply
  [ "$status" -eq 2 ]
  [ "$output" = 'insta-nix: use ./install.sh --menu for installation' ]
  run bash "$cli" sync flatpak-user
  [ "$status" -eq 13 ]
  [ "$output" = '--plan --read-only --user' ]
}
@test "update --apply validates new absolute evidence paths before dispatch" {
  evidence="$BATS_TEST_TMPDIR/evidence"
  mkdir -p "$evidence/real"
  ln -s real "$evidence/alias"
  printf 'existing\n' >"$evidence/existing"
  ln -s "$evidence/missing" "$evidence/dangling-old"
  ln -s "$evidence/missing" "$evidence/dangling-result"

  run bash "$cli" update --apply nixpkgs old "$evidence/new-result"
  [ "$status" -eq 2 ]
  run bash "$cli" update --apply nixpkgs "$evidence/new-old" "$evidence/new-old"
  [ "$status" -eq 2 ]
  run bash "$cli" update --apply nixpkgs "$evidence/existing" "$evidence/new-result"
  [ "$status" -eq 2 ]
  run bash "$cli" update --apply nixpkgs "$evidence/new-old" "$evidence/existing"
  [ "$status" -eq 2 ]
  run bash "$cli" update --apply nixpkgs "$evidence/dangling-old" "$evidence/new-result"
  [ "$status" -eq 2 ]
  run bash "$cli" update --apply nixpkgs "$evidence/new-old" "$evidence/dangling-result"
  [ "$status" -eq 2 ]
  run bash "$cli" update --apply nixpkgs "$evidence/real/old" "$evidence/alias/old"
  [ "$status" -eq 2 ]
  [ ! -e "$root/update-called" ]

  run bash "$cli" update --apply nixpkgs "$evidence/real/old" "$evidence/alias/result"
  [ "$status" -eq 11 ]
  [ "$(cat "$root/update-called")" = "nixpkgs $evidence/real/old $evidence/alias/result" ]
}
