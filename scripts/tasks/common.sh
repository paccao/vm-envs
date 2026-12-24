#!/usr/bin/env bash
# Shared helpers for VM task scripts.
# Source this file from other scripts.

# Read a field from a module's module.toml
# Usage: module_field <module_name> <field_name>
module_field() {
  local name="$1"
  local field="$2"
  local toml="modules/$name/module.toml"
  grep -E "^$field" "$toml" | cut -d'=' -f2 | tr -d ' "'
}

# Get the module type
module_type() {
  module_field "$1" "type"
}

# Validate module name and existence
validate_module() {
  local name="$1"
  if [[ ! "$name" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]] || [ ! -f "modules/$name/module.toml" ]; then
    echo "Unknown module: $name" >&2
    echo "Available modules:" >&2
    shopt -s nullglob
    for config in modules/*/module.toml; do
      echo "  $(basename "$(dirname "$config")")" >&2
    done
    exit 1
  fi
}

# Check if a libvirt domain exists
libvirt_exists() {
  virsh dominfo "$1" >/dev/null 2>&1
}

# Get libvirt domain state
libvirt_state() {
  virsh domstate "$1" 2>/dev/null || echo "unknown"
}

# Check if a Lima instance exists
lima_exists() {
  [ -f "$LIMA_HOME/$1/lima.yaml" ]
}

# Get Lima instance status
lima_status() {
  local status_format='{% raw %}{{.Status}}{% endraw %}'
  limactl list "$1" --format "$status_format" 2>/dev/null | tr '[:upper:]' '[:lower:]' || echo "unknown"
}
