# VM project environments

This project lets you spin up persistent virtual machines declaratively and idempotently - to quickly get an isolated playground to try something out in.

## Glossary

**module** - an umbrella term for a VM and its associated configurations in this project.

## Available modules

- **sandbox** (type: `nixos-lima`)
  A playground where I try out NixOS. Runs via Lima.

- **nix-secure-base** (type: `nixos-libvirt`)
  An isolated NixOS sandbox for running untrusted code. Built with Nix, runs on
  libvirt with strict zero-trust network isolation.

- **win11-base** (type: `windows-libvirt`)
  A Windows 11 sandbox for analyzing potentially malicious files. Runs on
  libvirt with strict zero-trust network isolation.

## Host assumptions

- x86-64 Linux host.
- mise already installed; shell activation is configured by the user.
- Package bootstrap mappings are provided for apt, dnf, and pacman.
- `setup` installs QEMU, QEMU image utilities, OVMF/edk2 UEFI firmware, Nix,
  OpenSSH client tools, libvirt, virt-install, virt-viewer, swtpm, and nftables
  from `[bootstrap.packages]`.
- On apt hosts, the Nix bootstrap uses `nix-setup-systemd` to configure the
  Nix daemon and `/etc/nix/nix.conf`.
- Lima (`limactl`) is installed as a mise-managed project tool.
- Nix must be usable by your user (for example, a running Nix daemon with
  access) to resolve `flake.lock` and build NixOS images.
- KVM is preferred (`/dev/kvm` readable and writable). QEMU can fall back to
  TCG, which is much slower.

Host packages come from your distribution's repositories; NixOS and
`nixos-lima` inputs are pinned by `flake.lock`.

## First setup

Review the project files, trust the mise config once, then run:

    mise trust
    mise run setup

The setup task applies declared host packages, creates/updates `flake.lock`
and `mise.lock`, installs project tools, configures libvirt networks and
nftables firewall rules for Windows modules, and checks host prerequisites.
Commit both lockfiles.

## VM tasks

    mise run vm-list
    mise run vm-start <module_name>
    mise run vm-stop <module_name>
    mise run vm-stop-all
    mise run vm-destroy <module_name>
    mise run vm-destroy-all
    mise run vm-console <module_name>   # Windows modules only
    mise run vm-ssh <module_name>
    mise run self-destruct

## How it works

### NixOS modules

**Lima type** (`sandbox`): On first start, `vm-start` builds its NixOS image
and Lima template, creates the Lima instance, starts it, copies the module's
`mise.toml` to `~/.config/mise/config.toml` in the guest, and runs `mise
install` in the guest. Later starts reuse the persistent disk.

**Libvirt type** (`nix-secure-base`): On first start, `vm-start` builds its
NixOS image, imports it as a libvirt disk, creates a domain with UEFI, SPICE
console, and virtio drivers, then starts the VM. The module's `mise.toml` is
copied to the guest via SSH after boot.

NixOS and `module.toml` changes are baked into a VM when it is created. Back up
anything needed, then destroy and recreate the VM to apply them.

### Windows modules

On first start, `vm-start` verifies the Windows ISO exists at `iso_path`,
creates a qcow2 disk, generates a libvirt domain with UEFI, TPM 2.0 (swtpm),
SPICE console, and virtio drivers, then starts the VM. The module's
`provision.ps1` is copied to the guest via SSH but not executed — run it
manually inside the guest.

Connect to the graphical console of any libvirt-backed module with:

    mise run vm-console <module_name>

This opens `virt-viewer` with SPICE tunneled over SSH.

## Network isolation (libvirt-backed modules)

All libvirt-backed modules (`nix-secure-base`, `win11-base`) run on their own
libvirt bridge (`br-<name>`) with a dedicated subnet. nftables rules provide
zero-trust isolation:

- **L2**: Bridge forwarding between VM ports is dropped — VMs cannot talk to each other.
- **L3**: All private networks (RFC1918, loopback, link-local, CGNAT) are blocked.
- **L3**: Host access is blocked except for established connections.
- **L2**: libvirt `clean-traffic` nwfilter prevents IP/MAC/ARP spoofing.
- Internet access is provided via masquerade NAT.
