# nix-secure-base

Isolated NixOS sandbox for running untrusted code with zero-trust network isolation.

## Network isolation

This VM runs on a dedicated libvirt bridge (`br-nix-secure-base`) with strict
nftables rules — same isolation as Windows modules:

- No L2 path to other VMs (separate bridge per VM)
- No access to host, LAN, or private networks
- Internet access via masquerade NAT only
- Anti-spoofing via libvirt `clean-traffic` nwfilter

## Setup

1. Run `mise run setup` to build the NixOS image and configure libvirt network
2. Run `mise run vm-start nix-secure-base` to create and start the VM
3. Connect via `mise run vm-console nix-secure-base` for graphical access
   or `mise run vm-ssh nix-secure-base` for shell access

## SSH access

    mise run vm-ssh nix-secure-base

## Graphical console

    mise run vm-console nix-secure-base

Opens `virt-viewer` with SPICE over SSH tunnel.
