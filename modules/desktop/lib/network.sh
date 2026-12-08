#!/usr/bin/env bash
# Shared NetworkManager queries. Keep caller-specific formats local:
# active_ethernet: Rofi uses "name on device"; Waybar uses "name<TAB>device".
# active_wifi_ap_line: Waybar adds RATE, shifting subsequent field positions.
# Mask escaped nmcli colons as \x01 before splitting, then restore them.

wifi_enabled() {
  [ "$(nmcli radio wifi)" = "enabled" ]
}

signal_icon() {
  local signal="${1:-0}"
  if ! [[ "$signal" =~ ^[0-9]+$ ]]; then
    signal=0
  fi

  if [ "$signal" -ge 80 ]; then
    printf '󰤨'
  elif [ "$signal" -ge 60 ]; then
    printf '󰤥'
  elif [ "$signal" -ge 40 ]; then
    printf '󰤢'
  elif [ "$signal" -ge 20 ]; then
    printf '󰤟'
  else
    printf '󰤯'
  fi
}

band_label() {
  local freq="${1%% *}"
  if ! [[ "$freq" =~ ^[0-9]+$ ]]; then
    printf '?'
    return
  fi

  if [ "$freq" -ge 5925 ]; then
    printf '6 GHz'
  elif [ "$freq" -ge 5000 ]; then
    printf '5 GHz'
  else
    printf '2.4 GHz'
  fi
}

security_label() {
  local security="${1:-}"
  if [ -z "$security" ] || [ "$security" = "--" ]; then
    printf 'Open'
  else
    printf '%s' "$security"
  fi
}

connection_ssid() {
  local uuid="$1"
  local name="${2:-}"
  local ssid=""

  if [ -n "$uuid" ]; then
    ssid="$(nmcli -g 802-11-wireless.ssid connection show "$uuid" 2>/dev/null | sed -n '1p' || true)"
  fi

  if [ -n "$ssid" ]; then
    printf '%s' "$ssid"
  elif [ -n "$name" ]; then
    printf '%s' "$name"
  fi
}
