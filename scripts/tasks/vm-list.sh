#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

status_format='{% raw %}{{.Status}}{% endraw %}'

shopt -s nullglob
configs=(modules/*/module.toml)
if [ -z "${configs[0]:-}" ]; then
  echo "No VM modules found."
  exit 0
fi

printf '%-20s %-18s %s\n' "MODULE" "TYPE" "STATE"
for config in "${configs[@]}"; do
  name="$(basename "$(dirname "$config")")"
  module_type="$(module_type "$name")"

  case "$module_type" in
    nixos-lima)
      if lima_exists "$name"; then
        state="$(lima_status "$name")"
      elif [ -e "$LIMA_HOME/$name" ]; then
        state="partial"
      else
        state="not created"
      fi
      ;;
    nixos-libvirt|windows-libvirt)
      if libvirt_exists "$name"; then
        state="$(libvirt_state "$name")"
      else
        state="not created"
      fi
      ;;
    *)
      state="unknown type: $module_type"
      ;;
  esac
  state="$(printf '%s' "$state" | tr '[:upper:]' '[:lower:]')"
  printf '%-20s %-18s %s\n' "$name" "$module_type" "$state"
done
