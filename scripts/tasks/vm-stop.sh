#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

name="${1:?Usage: vm-stop.sh <module>}"
validate_module "$name"

module_type="$(module_type "$name")"

case "$module_type" in
  nixos-lima)
    if ! lima_exists "$name"; then
      echo "$name: not created; nothing to stop"
      exit 0
    fi

    status="$(lima_status "$name")"
    if [ "$status" = "stopped" ]; then
      echo "$name: already stopped"
    elif [ "$status" = "running" ]; then
      limactl stop "$name"
      echo "$name: stopped; disk retained"
    else
      echo "$name: status is $status; attempting graceful stop" >&2
      limactl stop "$name"
      echo "$name: stopped; disk retained"
    fi
    ;;
  nixos-libvirt|windows-libvirt)
    if ! libvirt_exists "$name"; then
      echo "$name: not created; nothing to stop"
      exit 0
    fi

    state="$(libvirt_state "$name")"
    if [ "$state" = "shut off" ]; then
      echo "$name: already stopped"
    else
      sudo virsh shutdown "$name"
      echo "$name: stopped; disk retained"
    fi
    ;;
  *)
    echo "Unknown module type: $module_type" >&2
    exit 1
    ;;
esac
