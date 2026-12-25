# win11-base

Windows 11 sandbox VM for analyzing potentially malicious files.

## Network isolation

This VM runs on a dedicated libvirt bridge (`br-win11-base`) with strict
nftables rules:

- No L2 path to other VMs (separate bridge per VM)
- No access to host, LAN, or private networks
- Internet access via masquerade NAT only
- Anti-spoofing via libvirt `clean-traffic` nwfilter

## Setup

1. Download Windows 11 ISO and place it in `iso/Win11_24H2.iso`
2. Run `mise run setup` to configure libvirt network and firewall
3. Run `mise run vm-start win11-base` to create and start the VM
4. Connect via `mise run vm-console win11-base` for graphical access
5. Run `provision.ps1` inside the guest manually

## SSH access

    ssh -p 2292 <user>@localhost

## Graphical console

    mise run vm-console win11-base

Opens `virt-viewer` with SPICE over SSH tunnel.
