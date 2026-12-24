#!/usr/bin/env bash
# Setup libvirt networks and nftables firewall rules for libvirt-backed modules.
# Idempotent: safe to re-run. Generates per-module bridge + firewall from templates.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
LIBVIRT_DIR="$PROJECT_ROOT/libvirt"
MODULES_DIR="$PROJECT_ROOT/modules"

# Check prerequisites
for cmd in virsh nft sysctl; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "Missing required command: $cmd" >&2
    exit 1
  fi
done

# Enable IP forwarding
if [ -f "$LIBVIRT_DIR/sysctl.conf" ]; then
  sudo tee /etc/sysctl.d/99-vm-envs.conf < "$LIBVIRT_DIR/sysctl.conf" >/dev/null
  sudo sysctl --system >/dev/null 2>&1
  echo "IP forwarding enabled."
fi

# Find all libvirt-backed modules
shopt -s nullglob
for module_dir in "$MODULES_DIR"/*/; do
  module_name="$(basename "$module_dir")"
  module_toml="$module_dir/module.toml"
  [ -f "$module_toml" ] || continue

  # Check type — libvirt-backed modules are nixos-libvirt and windows-libvirt
  module_type="$(grep -E '^type' "$module_toml" | cut -d'"' -f2)"
  case "$module_type" in
    nixos-libvirt|windows-libvirt)
      ;;
    *)
      continue
      ;;
  esac

  echo "Setting up network for module: $module_name"

  # Extract subnet from ip_address (e.g., 10.248.1.10 -> 10.248.1.0/24)
  ip_addr="$(grep -E '^ip_address' "$module_toml" | cut -d'"' -f2)"
  subnet="$(echo "$ip_addr" | sed 's/\.[0-9]*$/.0\/24/')"
  gateway="$(echo "$subnet" | sed 's/\.0\/24$/.254/')"
  name_underscore="${module_name//-/_}"

  # Generate libvirt network XML from template
  network_xml="$(mktemp)"
  sed -e "s/{{name}}/$module_name/g" \
      -e "s/{{gateway}}/$gateway/g" \
      "$LIBVIRT_DIR/network.xml.template" > "$network_xml"

  # Define and start the libvirt network
  if virsh net-info "$module_name" >/dev/null 2>&1; then
    echo "  Network $module_name already exists, skipping."
  else
    sudo virsh net-define "$network_xml"
    sudo virsh net-autostart "$module_name"
    sudo virsh net-start "$module_name"
    echo "  Network $module_name created and started."
  fi
  rm -f "$network_xml"

  # Generate nftables rules from template
  nftables_conf="$(mktemp)"
  sed -e "s/{{name}}/$module_name/g" \
      -e "s/{{name_underscore}}/$name_underscore/g" \
      -e "s|{{subnet}}|$subnet|g" \
      "$LIBVIRT_DIR/nftables.conf.template" > "$nftables_conf"

  # Install nftables rules
  sudo mkdir -p /etc/nftables.d
  sudo cp "$nftables_conf" "/etc/nftables.d/vm-$module_name.conf"
  sudo nft -f "/etc/nftables.d/vm-$module_name.conf"
  echo "  nftables rules installed for $module_name."
  rm -f "$nftables_conf"
done

echo "Libvirt setup complete."
