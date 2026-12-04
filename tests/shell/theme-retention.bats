#!/usr/bin/env bats

setup() {
  root="$BATS_TEST_TMPDIR/theme"
  export READLINK_BIN="$(command -v readlink)" LN_BIN="$(command -v ln)" MV_BIN="$(command -v mv)"
  mkdir -p "$root/generations/old"
  ln -s generations/old "$root/current"
  mkdir -p "$root/.stage.new"
  ln -s generations/new "$root/.stage.new/next"
}

@test "publish keeps previous generation and refuses unsafe current links" {
  run bash -c 'source "$1"; theme_publish "$2" "$2/.stage.new" generations/new' _ \
    "$REPO_ROOT/modules/desktop/theme/lib/publish-generation.sh" "$root"
  [ "$status" -eq 0 ]
  [ "$(readlink "$root/current")" = generations/new ]
  [ "$(readlink "$root/previous")" = generations/old ]
  [ -d "$root/generations/old" ]
  [ -d "$root/generations/new" ]

  rm "$root/current"
  ln -s ../../outside "$root/current"
  mkdir "$root/.stage.second"
  ln -s generations/second "$root/.stage.second/next"
  run bash -c 'source "$1"; theme_publish "$2" "$2/.stage.second" generations/second' _ \
    "$REPO_ROOT/modules/desktop/theme/lib/publish-generation.sh" "$root"
  [ "$status" -ne 0 ]
  [ "$(readlink "$root/current")" = ../../outside ]
  [ "$(readlink "$root/previous")" = generations/old ]
  [ -d "$root/.stage.second" ]
}
