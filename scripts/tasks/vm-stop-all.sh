#!/usr/bin/env bash
set -euo pipefail

failed=0

# Stop Lima VMs
if [ -d "$LIMA_HOME" ]; then
  instances="$(limactl list --quiet 2>/dev/null || true)"
  if [ -n "$instances" ]; then
    status_format='{% raw %}{{.Status}}{% endraw %}'
    while IFS= read -r name; do
      [ -n "$name" ] || continue
      status="$(limactl list "$name" --format "$status_format" 2>/dev/null | tr '[:upper:]' '[:lower:]' || echo "unknown")"
      if [ "$status" = "running" ]; then
        if limactl stop "$name"; then
          echo "$name: stopped; disk retained"
        else
          echo "$name: failed to stop" >&2
          failed=1
        fi
      fi
    done <<< "$instances"
  fi
fi

# Stop libvirt VMs
for domain in $(sudo virsh list --name 2>/dev/null || true); do
  state="$(sudo virsh domstate "$domain" 2>/dev/null || echo "unknown")"
  if [ "$state" != "shut off" ]; then
    if sudo virsh shutdown "$domain"; then
      echo "$domain: stopped; disk retained"
    else
      echo "$domain: failed to stop" >&2
      failed=1
    fi
  fi
done

if [ "$failed" -eq 0 ]; then
  echo "All VMs stopped."
fi
exit "$failed"
