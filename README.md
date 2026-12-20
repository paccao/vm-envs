# VM project environments

This project lets you spin up persistent virtual machines declaratively and idempotently - to quickly get an isolated playground to try something out in.

## Glossary

**module** - an umbrella term for a VM and its associated configurations in this project.

## Available modules

- **nix_test**
  A playground where I try out NixOS

In the future support for other VMs might come.

## Host assumptions

- x86-64 Linux host.
- mise already installed; shell activation is configured by the user.
- Package bootstrap mappings are provided for apt, dnf, and pacman.
- Nix, QEMU, OpenSSH client tools, and Python are required.
- KVM is preferred. QEMU can fall back to TCG, which is much slower.

## First setup

Review the project files, trust the mise config once, then run:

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

`vm-stop` and `vm-stop-all` retain the VM disks. Destroy tasks prompt before
removing VM data. Self-destruct also removes `.venv`; it deliberately leaves
shared mise runtimes, mise itself, and host system packages installed.

VM disks, private SSH keys, QEMU logs, and known-host records are stored under
`.state/`, which is ignored by Git. A first start builds the NixOS image and
creates the persistent disk. Later starts reuse that disk and synchronize
the module's `mise.toml` over SSH before running `mise install`.

The VM gets no host directory mounts or SSH-agent forwarding. QEMU user-mode
networking allows outbound guest connections and forwards SSH only to a
loopback host port. Network access still means software in the guest can
reach external services, and the guest may be able to reach services exposed
by the host through QEMU's user-network gateway. Do not put secrets in the
guest.

NixOS changes are baked into the VM disk on its first creation. To apply
changes to a module's NixOS configuration, back up anything needed and
destroy/recreate that VM. The module's mise config is synchronized on every
start.
