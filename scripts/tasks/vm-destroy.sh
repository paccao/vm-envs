#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

name="${1:?Usage: vm-destroy.sh <module>}"
validate_module "$name"

module_type="$(module_type "$name")"

case "$module_type" in
  nixos-lima)
    if [ "$STATE_DIR" != "{{config_root}}/.state" ] || [ "$LIMA_HOME" != "{{config_root}}/.state/lima" ]; then
      echo "Refusing to use unexpected state paths." >&2
      exit 1
    fi

    instance_dir="$LIMA_HOME/$name"
    if [ ! -e "$instance_dir" ]; then
      echo "$name: no VM data to delete"
      exit 0
    fi

    printf 'Type DELETE %s to delete this VM and all its data: ' "$name"
    if ! read -r answer; then
      echo
      echo "No confirmation provided; no data was deleted." >&2
      exit 1
    fi
    if [ "$answer" != "DELETE $name" ]; then
      echo "Confirmation did not match; no data was deleted." >&2
      exit 1
    fi

    if [ -f "$instance_dir/lima.yaml" ]; then
      limactl delete --force "$name"
    elif [ -d "$instance_dir" ]; then
      rm -rf "$instance_dir"
    else
      rm -f "$instance_dir"
    fi
    echo "$name: VM data deleted"
    ;;
  nixos-libvirt|windows-libvirt)
    vm_dir="$LIBVIRT_STATE_DIR/$name"
    if [ ! -e "$vm_dir" ] && ! libvirt_exists "$name"; then
      echo "$name: no VM data to delete"
      exit 0
    fi

    printf 'Type DELETE %s to delete this VM and all its data: ' "$name"
    if ! read -r answer; then
      echo
      echo "No confirmation provided; no data was deleted." >&2
      exit 1
    fi
    if [ "$answer" != "DELETE $name" ]; then
      echo "Confirmation did not match; no data was deleted." >&2
      exit 1
    fi

    if libvirt_exists "$name"; then
      sudo virsh destroy "$name" 2>/dev/null || true
      sudo virsh undefine "$name" --nvram 2>/dev/null || sudo virsh undefine "$name"
    fi

    if [ -d "$vm_dir" ]; then
      rm -rf "$vm_dir"
    fi
    echo "$name: VM data deleted"
    ;;
  *)
    echo "Unknown module type: $module_type" >&2
    exit 1
    ;;
esac
