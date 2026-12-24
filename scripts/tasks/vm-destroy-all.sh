#!/usr/bin/env bash
set -euo pipefail

if [ "$STATE_DIR" != "{{config_root}}/.state" ] || [ "$LIMA_HOME" != "{{config_root}}/.state/lima" ]; then
  echo "Refusing to use unexpected state paths." >&2
  exit 1
fi

printf 'Type DELETE ALL to delete all project VM data: '
if ! read -r answer; then
  echo
  echo "No confirmation provided; no data was deleted." >&2
  exit 1
fi
if [ "$answer" != "DELETE ALL" ]; then
  echo "Confirmation did not match; no data was deleted." >&2
  exit 1
fi

failed=0

# Delete Lima VMs
if [ -d "$LIMA_HOME" ]; then
  instances="$(limactl list --quiet 2>/dev/null || true)"
  while IFS= read -r instance; do
    [ -n "$instance" ] || continue
    if [ -f "$LIMA_HOME/$instance/lima.yaml" ]; then
      if ! limactl delete --force "$instance"; then
        echo "$instance: failed to delete" >&2
        failed=1
      fi
    else
      rm -rf "$LIMA_HOME/$instance"
    fi
  done <<< "$instances"
  rm -rf "${LIMA_HOME:?}"
fi

# Delete libvirt VMs
for domain in $(sudo virsh list --all --name 2>/dev/null || true); do
  if ! sudo virsh destroy "$domain" 2>/dev/null; then
    echo "$domain: failed to destroy" >&2
    failed=1
  fi
  if ! sudo virsh undefine "$domain" --nvram 2>/dev/null; then
    sudo virsh undefine "$domain" 2>/dev/null || true
  fi
done

if [ -d "$LIBVIRT_STATE_DIR" ]; then
  rm -rf "${LIBVIRT_STATE_DIR:?}"
fi

if [ "$failed" -ne 0 ]; then
  echo "Some VMs could not be deleted; remaining data was kept." >&2
  exit 1
fi

echo "All project VM data deleted."
