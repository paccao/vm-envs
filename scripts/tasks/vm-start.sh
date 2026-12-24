#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$(dirname "$SCRIPT_DIR")")"
LIBVIRT_DIR="$PROJECT_ROOT/libvirt"
source "$SCRIPT_DIR/common.sh"

name="${1:?Usage: vm-start.sh <module>}"
validate_module "$name"

module_toml="modules/$name/module.toml"
module_type="$(module_type "$name")"

case "$module_type" in
  nixos-lima)
    status_format='{% raw %}{{.Status}}{% endraw %}'
    if [ "$STATE_DIR" != "{{config_root}}/.state" ] || [ "$LIMA_HOME" != "{{config_root}}/.state/lima" ]; then
      echo "Refusing to use unexpected state paths." >&2
      exit 1
    fi
    instance_dir="$LIMA_HOME/$name"

    if [ -e "$instance_dir" ] && [ ! -f "$instance_dir/lima.yaml" ]; then
      echo "$name: partial instance data exists at $instance_dir" >&2
      echo "Resolve or remove $instance_dir before retrying." >&2
      exit 1
    fi

    status=""
    if [ -f "$instance_dir/lima.yaml" ]; then
      status="$(lima_status "$name")"
    fi

    if [ -z "$status" ]; then
      echo "$name: building NixOS image"
      nix build --no-link ".#packages.x86_64-linux.${name}-image"
      echo "$name: preparing Lima template"
      template="$(nix build --no-link --print-out-paths ".#packages.x86_64-linux.${name}-template")"
      echo "$name: creating Lima instance"
      if ! limactl create --name "$name" --tty=false "$template"; then
        rm -rf "$instance_dir"
        echo "$name: instance creation failed; removed partial instance data" >&2
        exit 1
      fi
      status="stopped"
    fi

    if [ "$status" != "running" ]; then
      echo "$name: starting VM"
      limactl start --tty=false "$name"
    fi

    echo "$name: synchronizing mise config"
    limactl shell --workdir /home/dev "$name" -- mkdir -p /home/dev/.config/mise
    limactl copy "modules/$name/mise.toml" "$name:/home/dev/.config/mise/config.toml"
    limactl shell --workdir /home/dev "$name" -- mise install
    echo "$name: ready"
    ;;
  nixos-libvirt)
    memory_mib="$(module_field "$name" memory_mib)"
    cpus="$(module_field "$name" cpus)"
    ssh_port="$(module_field "$name" ssh_port)"
    spice_port="$(module_field "$name" spice_port)"

    vm_dir="$LIBVIRT_STATE_DIR/$name"
    mkdir -p "$vm_dir"

    if libvirt_exists "$name"; then
      state="$(libvirt_state "$name")"
      if [ "$state" = "running" ]; then
        echo "$name: already running"
      else
        echo "$name: starting VM"
        sudo virsh start "$name"
      fi
    else
      echo "$name: building NixOS image"
      image_dir="$(nix build --no-link --print-out-paths ".#packages.x86_64-linux.${name}-image")"

      # Find the qcow2 file inside the image directory
      qcow2_file="$(find "$image_dir" -name '*.qcow2' -type f | head -1)"
      if [ -z "$qcow2_file" ]; then
        echo "$name: no qcow2 found in Nix image output at $image_dir" >&2
        exit 1
      fi

      disk_path="$vm_dir/disk.qcow2"
      if [ ! -f "$disk_path" ]; then
        echo "$name: importing NixOS image to libvirt disk"
        cp "$qcow2_file" "$disk_path"
        chmod u+w "$disk_path"
      fi

      # Generate domain XML from template
      domain_xml="$(mktemp)"
      sed -e "s/{{name}}/$name/g" \
          -e "s/{{memory_mib}}/$memory_mib/g" \
          -e "s/{{cpus}}/$cpus/g" \
          -e "s|{{vm_dir}}|$vm_dir|g" \
          -e "s|{{disk_path}}|$disk_path|g" \
          -e "s/{{spice_port}}/$spice_port/g" \
          "$LIBVIRT_DIR/domain.xml.template" > "$domain_xml"

      sudo virsh define "$domain_xml"
      rm -f "$domain_xml"
      sudo virsh start "$name"
    fi

    echo "$name: synchronizing mise config"
    sleep 15
    ssh -p "$ssh_port" -o StrictHostKeyChecking=no "$USER@localhost" \
      "mkdir -p /home/dev/.config/mise" 2>/dev/null || true
    scp -P "$ssh_port" -o StrictHostKeyChecking=no \
      "modules/$name/mise.toml" "$USER@localhost:/home/dev/.config/mise/config.toml" 2>/dev/null || true
    ssh -p "$ssh_port" -o StrictHostKeyChecking=no "$USER@localhost" \
      "cd /home/dev && mise install" 2>/dev/null || true

    echo "$name: ready"
    echo "  SSH:    mise run vm-ssh $name"
    echo "  Console: mise run vm-console $name"
    ;;
  windows-libvirt)
    memory_mib="$(module_field "$name" memory_mib)"
    cpus="$(module_field "$name" cpus)"
    ssh_port="$(module_field "$name" ssh_port)"
    spice_port="$(module_field "$name" spice_port)"
    iso_path="$(module_field "$name" iso_path)"

    if [ ! -f "$iso_path" ]; then
      echo "$name: Windows ISO not found at $iso_path" >&2
      echo "Download the Windows 11 ISO and place it there, then retry." >&2
      exit 1
    fi

    vm_dir="$LIBVIRT_STATE_DIR/$name"
    mkdir -p "$vm_dir"

    if libvirt_exists "$name"; then
      state="$(libvirt_state "$name")"
      if [ "$state" = "running" ]; then
        echo "$name: already running"
      else
        echo "$name: starting VM"
        sudo virsh start "$name"
      fi
    else
      echo "$name: creating Windows VM"
      mkdir -p "$vm_dir/tpm"
      disk_path="$vm_dir/disk.qcow2"
      if [ ! -f "$disk_path" ]; then
        qemu-img create -f qcow2 "$disk_path" 100G
      fi

      sudo virt-install \
        --name "$name" \
        --memory "$memory_mib" \
        --vcpus "$cpus" \
        --disk "path=$disk_path,format=qcow2,bus=virtio" \
        --disk "path=$iso_path,device=cdrom,permanent=yes" \
        --import \
        --os-variant win11 \
        --virt-type kvm \
        --network "bridge=br-$name,model=virtio" \
        --graphics spice,port="$spice_port",listen=127.0.0.1 \
        --video qxl \
        --uefi \
        --tpm model=tpm-tis,version=2.0 \
        --noautoconsole \
        --noreboot

      sudo virsh start "$name"
    fi

    echo "$name: copying provision.ps1 to guest"
    sleep 10
    scp -P "$ssh_port" -o StrictHostKeyChecking=no \
      "modules/$name/provision.ps1" "$USER@localhost:C:\\provision.ps1" || \
      echo "$name: could not copy provision.ps1 (SSH may not be ready yet). Run manually."

    echo "$name: ready"
    echo "  SSH:    mise run vm-ssh $name"
    echo "  Console: mise run vm-console $name"
    ;;
  *)
    echo "Unknown module type: $module_type" >&2
    exit 1
    ;;
esac
