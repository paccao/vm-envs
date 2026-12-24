#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

name="${1:?Usage: vm-ssh.sh <module>}"
validate_module "$name"

module_type="$(module_type "$name")"

case "$module_type" in
  nixos-lima)
    if ! lima_exists "$name"; then
      echo "$name: not created. Run: mise run vm-start $name" >&2
      exit 1
    fi
    limactl shell "$name"
    ;;
  nixos-libvirt|windows-libvirt)
    ssh_port="$(module_field "$name" ssh_port)"
    if ! libvirt_exists "$name"; then
      echo "$name: VM not found. Run: mise run vm-start $name" >&2
      exit 1
    fi
    state="$(libvirt_state "$name")"
    if [ "$state" != "running" ]; then
      echo "$name: VM is not running (state: $state)" >&2
      exit 1
    fi
    ssh -p "$ssh_port" -o StrictHostKeyChecking=no "$USER@localhost"
    ;;
  *)
    echo "Unknown module type: $module_type" >&2
    exit 1
    ;;
esac
