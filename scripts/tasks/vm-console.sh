#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

name="${1:?Usage: vm-console.sh <module>}"
validate_module "$name"

module_type="$(module_type "$name")"

case "$module_type" in
  nixos-libvirt|windows-libvirt)
    ;;
  *)
    echo "$name: vm-console is only available for libvirt-backed modules" >&2
    exit 1
    ;;
esac

if ! libvirt_exists "$name"; then
  echo "$name: VM not found. Run: mise run vm-start $name" >&2
  exit 1
fi

state="$(libvirt_state "$name")"
if [ "$state" != "running" ]; then
  echo "$name: VM is not running (state: $state)" >&2
  exit 1
fi

echo "Opening console for $name via virt-viewer..."
virt-viewer --connect qemu+ssh:///system/"$name"
