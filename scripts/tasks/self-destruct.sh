#!/usr/bin/env bash
set -euo pipefail

printf 'Type SELF-DESTRUCT to delete all project VM data, uninstall project mise tools, and untrust this config: '
if ! read -r answer; then
  echo
  echo "No confirmation provided; nothing was removed." >&2
  exit 1
fi
if [ "$answer" != "SELF-DESTRUCT" ]; then
  echo "Confirmation did not match; nothing was removed." >&2
  exit 1
fi

if [ "$STATE_DIR" != "{{config_root}}/.state" ] || [ "$LIMA_HOME" != "{{config_root}}/.state/lima" ]; then
  echo "Refusing to use unexpected state paths." >&2
  exit 1
fi

cleanup_failed=0

# Stop and delete Lima VMs
if [ -d "$LIMA_HOME" ]; then
  if ! command -v limactl >/dev/null 2>&1; then
    echo "limactl is required to stop project VMs; keeping $STATE_DIR." >&2
    cleanup_failed=1
  else
    if ! instances="$(limactl list --quiet 2>/dev/null)"; then
      echo "Cannot list project VMs; keeping $STATE_DIR." >&2
      cleanup_failed=1
      instances=""
    fi
    while IFS= read -r instance; do
      [ -n "$instance" ] || continue
      if ! limactl delete --force "$instance"; then
        echo "$instance: failed to delete" >&2
        cleanup_failed=1
      fi
    done <<< "$instances"
  fi
fi

# Stop and delete libvirt VMs
for domain in $(sudo virsh list --all --name 2>/dev/null || true); do
  if ! sudo virsh destroy "$domain" 2>/dev/null; then
    echo "$domain: failed to destroy" >&2
    cleanup_failed=1
  fi
  if ! sudo virsh undefine "$domain" --nvram 2>/dev/null; then
    sudo virsh undefine "$domain" 2>/dev/null || true
  fi
done

if [ "$cleanup_failed" -eq 0 ]; then
  if ! rm -rf "${STATE_DIR:?}"; then
    echo "Failed to remove $STATE_DIR." >&2
    cleanup_failed=1
  fi
else
  echo "Keeping $STATE_DIR for manual recovery." >&2
fi

if ! mise uninstall --project --yes; then
  echo "Failed to uninstall project mise tools." >&2
  cleanup_failed=1
fi
if ! mise trust --untrust; then
  echo "Failed to untrust the project mise config." >&2
  cleanup_failed=1
fi

if [ "$cleanup_failed" -ne 0 ]; then
  echo "Self-destruct finished with errors; see messages above." >&2
  exit 1
fi

echo "Removed project VM data and project mise tools."
echo "Host system packages (QEMU, OVMF, Nix, OpenSSH, libvirt) and mise itself were left installed."
