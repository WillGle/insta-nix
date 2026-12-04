# Publish while the caller holds the theme lock. All retained links are
# validated before publication; no generations are deleted here.
theme_publish() {
  local root="$1" stage="$2" generation="$3" current old previous tmp
  current="$root/current"
  previous="$root/previous"
  [[ -d "$root/generations" && ! -L "$root/generations" ]] || return 1
  [[ "$generation" =~ ^generations/[A-Za-z0-9]+$ && "$stage" == "$root/.stage.${generation#generations/}" ]] || return 1
  [[ -d "$stage" && ! -L "$stage" && -L "$stage/next" && "$("$READLINK_BIN" -- "$stage/next")" == "$generation" ]] || return 1
  [[ ! -e "$root/$generation" && ! -L "$root/$generation" ]] || return 1
  if [[ -e "$previous" || -L "$previous" ]]; then
    [[ -L "$previous" ]] || return 1
    old="$("$READLINK_BIN" -- "$previous")"
    theme_valid_target "$root" "$old" || return 1
  fi
  old=""
  if [[ -e "$current" || -L "$current" ]]; then
    [[ -L "$current" ]] || return 1
    old="$("$READLINK_BIN" -- "$current")"
    theme_valid_target "$root" "$old" || return 1
  fi
  if [[ -n "$old" ]]; then
    tmp="$stage/previous-next"
    "$LN_BIN" -s -- "$old" "$tmp"
    "$MV_BIN" -Tf -- "$tmp" "$previous"
  fi
  "$MV_BIN" -- "$stage" "$root/$generation"
  "$MV_BIN" -Tf -- "$root/$generation/next" "$current"
}

theme_valid_target() {
  local root="$1" target="$2"
  if [[ "$target" =~ ^generations/[A-Za-z0-9]+$ ]]; then
    [[ -d "$root/$target" && ! -L "$root/$target" ]]
  elif [[ "$target" =~ ^/nix/store/[a-z0-9]{32}-insta-nix-theme-seed$ ]]; then
    [[ -d "$target" && ! -L "$target" ]]
  else
    return 1
  fi
}
