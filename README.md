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

Each module lives in `modules/<name>/` and contains:

- `module.toml` - VM metadata (`name`, `type`, `memory_mib`, `cpus`, `ssh_port`, plus type-specific fields).
- `nixos.nix` - module-specific NixOS configuration (nixos modules only).
- `mise.toml` - mise configuration synchronized into the guest on start (nixos modules only).
- `provision.ps1` - PowerShell provisioning script (windows modules only, run manually).
- `iso/` - Windows ISO files (windows modules only, gitignored).

## Module types

The `type` field in `module.toml` encodes both the guest OS and the hypervisor:

| Type | Guest OS | Hypervisor | Image source |
|------|----------|------------|--------------|
| `nixos-lima` | NixOS | Lima + QEMU SLIRP | Built by flake |
| `nixos-libvirt` | NixOS | libvirt + QEMU/KVM | Built by flake |
| `windows-libvirt` | Windows | libvirt + QEMU/KVM | User-provided ISO |

### NixOS modules

Both `nixos-lima` and `nixos-libvirt` modules get their image built by the
flake (`<name>-image` package). `nixos-lima` modules also get a
`<name>-template` package for the Lima configuration.

### Windows modules

`windows-libvirt` modules use `virt-install` to create the VM from a
user-provided ISO specified in `iso_path`.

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

### NixOS modules

**`nixos-lima`** (`sandbox`): On first start, `vm-start` builds its NixOS image
and Lima template, creates the Lima instance, starts it, copies the module's
`mise.toml` to `~/.config/mise/config.toml` in the guest, and runs `mise
install` in the guest. Later starts reuse the persistent disk.

**`nixos-libvirt`** (`nix-secure-base`): On first start, `vm-start` builds its
NixOS image, imports it as a libvirt disk, creates a domain with UEFI, SPICE
console, and virtio drivers, then starts the VM. The module's `mise.toml` is
copied to the guest via SSH after boot.

NixOS and `module.toml` changes are baked into a VM when it is created. Back up
anything needed, then destroy and recreate the VM to apply them.

### Windows modules

**`windows-libvirt`** (`win11-base`): On first start, `vm-start` verifies the
Windows ISO exists at `iso_path`, creates a qcow2 disk, generates a libvirt
domain with UEFI, TPM 2.0 (swtpm), SPICE console, and virtio drivers, then
starts the VM. The module's `provision.ps1` is copied to the guest via SSH but
not executed — run it manually inside the guest.

Connect to the graphical console of any libvirt-backed module with:

    mise run vm-console <module_name>

This opens `virt-viewer` with SPICE tunneled over SSH.

## Network isolation (libvirt-backed modules)

All libvirt-backed modules (`nixos-libvirt` and `windows-libvirt` types) run on
their own libvirt bridge (`br-<name>`) with a dedicated subnet. nftables rules
provide zero-trust isolation:

- **L2**: Bridge forwarding between VM ports is dropped — VMs cannot talk to each other.
- **L3**: All private networks (RFC1918, loopback, link-local, CGNAT) are blocked.
- **L3**: Host access is blocked except for established connections.
- **L2**: libvirt `clean-traffic` nwfilter prevents IP/MAC/ARP spoofing.
- Internet access is provided via masquerade NAT.

## Isolation

The Lima template uses `plain: true` with no host directory mounts, no dynamic
port forwards, no SSH agent or X11 forwarding, no loading of host `~/.ssh`
public keys, no proxy environment propagation, and containerd disabled. SSH is
forwarded only to a loopback host port. Lima generates a project-local SSH key
pair under `.state/lima/_config`; only its public key is placed in the guest,
and host SSH keys or an SSH agent are never exposed to the guest.

QEMU user-mode networking is not a host firewall. The guest can make outbound
connections, and with QEMU the guest may also reach services exposed by the
host through the user-network gateway (potentially including host loopback
services). Lima's `networkOpts.hostLoopback: false` is not supported for the
`qemu` driver, so this setup cannot disable that gateway access. Do not put
secrets in the guest, and bind or firewall sensitive host services accordingly.

## Guest privileges and SSH keys

The guest dev user does not have passwordless sudo or wheel Nix trust. Lima's
boot initialization may still add the user to wheel, but sudo requires a
password and no password is configured. SSH allows only the dev user and
disables agent and X11 forwarding. Lima's required SSH port forwarding remains
enabled for guest access.

Private host SSH keys are never copied to the guest. The guest stores the public
key required for login and its own SSH host key.

Lima state, VM disks, generated SSH keys, logs, and known-host records are kept
under `.state/lima`, which is ignored by Git. Libvirt state for Windows modules
is kept under `.state/libvirt`, also ignored by Git. The NixOS image is built
into the Nix store and supplied to Lima at creation. These tasks do not run Nix
garbage collection.
