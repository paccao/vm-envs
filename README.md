# VM project environments

This project lets you spin up persistent virtual machines declaratively and idempotently - to quickly get an isolated playground to try something out in.

## Glossary

**module** - an umbrella term for a VM and its associated configurations in this project.

## Available modules

- **sandbox**
  A playground where I try out NixOS

Each module lives in `modules/<name>/` and contains:

- `module.toml` - VM metadata (`name`, `memory_mib`, `cpus`, `ssh_port`).
- `nixos.nix` - module-specific NixOS configuration.
- `mise.toml` - mise configuration synchronized into the guest on start.

The flake reads `module.toml` and exposes a `nixosConfigurations.<name>` system
plus `<name>-image` and `<name>-template` packages under `packages.x86_64-linux`.
The image is a NixOS `qemu-efi` qcow2 image, and the template is the per-module
Lima configuration for QEMU.

## Host assumptions

- x86-64 Linux host.
- mise already installed; shell activation is configured by the user.
- Package bootstrap mappings are provided for apt, dnf, and pacman.
- `setup` installs QEMU, QEMU image utilities, OVMF/edk2 UEFI firmware, Nix,
  and OpenSSH client tools from `[bootstrap.packages]`.
- On apt hosts, the Nix bootstrap uses `nix-setup-systemd` to configure the
  Nix daemon and `/etc/nix/nix.conf`.
- Lima (`limactl`) is installed as a mise-managed project tool.
- Nix must be usable by your user (for example, a running Nix daemon with
  access) to resolve `flake.lock` and build images.
- KVM is preferred (`/dev/kvm` readable and writable). QEMU can fall back to
  TCG, which is much slower.

Host packages come from your distribution's repositories; NixOS and
`nixos-lima` inputs are pinned by `flake.lock`.

## First setup

Review the project files, trust the mise config once, then run:

    mise trust
    mise run setup

The setup task applies declared host packages, creates/updates `flake.lock`
and `mise.lock`, installs project tools, and checks host prerequisites.
Commit both lockfiles.

## VM tasks

    mise run vm-list
    mise run vm-start <module_name>
    mise run vm-stop <module_name>
    mise run vm-stop-all
    mise run vm-destroy <module_name>
    mise run vm-destroy-all
    mise run self-destruct

On first start for a module, `vm-start` builds its NixOS image and Lima
template, creates the Lima instance, starts it, copies the module's `mise.toml`
to `~/.config/mise/config.toml` in the guest, and runs `mise install` in the
guest. Later starts reuse the persistent disk and synchronize the module's
mise config again.

NixOS and `module.toml` changes are baked into a VM when it is created. Back up
anything needed, then destroy and recreate the VM to apply them.

`vm-stop` and `vm-stop-all` retain the VM disks. Destroy tasks prompt for exact
confirmation before removing VM data. `vm-destroy-all` removes all project Lima
state, including the shared generated SSH key. `self-destruct` also deletes the
project `.state` directory, uninstalls installed versions requested by this
project's mise config (`mise uninstall --project --yes`), and untrusts the
project mise config. If a VM cannot be deleted, `self-destruct` keeps `.state`
for manual recovery, still attempts the mise cleanup, and exits nonzero.
Installed versions are shared with other projects, so another project may need
to reinstall the same version later. Self-destruct deliberately leaves QEMU,
OVMF, Nix, OpenSSH, mise itself, and other host packages installed. Trust the
mise config again before using the project after self-destruct.

Lima state, VM disks, generated SSH keys, logs, and known-host records are kept
under `.state/lima`, which is ignored by Git. The NixOS image is built into the
Nix store and supplied to Lima at creation. These tasks do not run Nix garbage
collection.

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
