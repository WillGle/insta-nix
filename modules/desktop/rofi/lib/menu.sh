#!/usr/bin/env bash
# Shared Rofi markup helper.

escape_markup() {
  local value="${1:-}"
  # Quote replacements so Bash 5.2+ treats & literally.
  value="${value//&/"&amp;"}"
  value="${value//</"&lt;"}"
  value="${value//>/"&gt;"}"
  printf '%s' "$value"
}
