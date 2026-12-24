{
  description = "Declarative VM environments (NixOS via Lima, Windows via libvirt)";

  # Pin NixOS and Lima integration to compatible package sets.
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";

    nixos-lima = {
      url = "github:nixos-lima/nixos-lima";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.nixpkgs-unstable.follows = "nixpkgs";
    };
  };

  outputs =
    { nixpkgs, nixos-lima, ... }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      lib = nixpkgs.lib;

      # Discover modules and validate their TOML metadata.
      modulesDir = ./modules;
      moduleNames = builtins.attrNames (
        lib.filterAttrs (_: type: type == "directory") (builtins.readDir modulesDir)
      );

      metadata = lib.genAttrs moduleNames (
        name:
        let
          meta = builtins.fromTOML (
            builtins.readFile (modulesDir + "/${name}/module.toml")
          );
          isPositiveInt = value: builtins.isInt value && value > 0;
          isPort = value: builtins.isInt value && value >= 1 && value <= 65535;
          validTypes = [ "nixos-lima" "nixos-libvirt" "windows-libvirt" ];
        in
        if (meta.name or null) != name then
          throw "modules/${name}/module.toml must set name = \"${name}\""
        else if !builtins.elem (meta.type or "") validTypes then
          throw "modules/${name}/module.toml must set type to one of: nixos-lima, nixos-libvirt, windows-libvirt"
        else if !(isPositiveInt (meta.cpus or null)) then
          throw "modules/${name}/module.toml must set cpus to a positive integer"
        else if !(isPositiveInt (meta.memory_mib or null)) then
          throw "modules/${name}/module.toml must set memory_mib to a positive integer"
        else if !(isPort (meta.ssh_port or null)) then
          throw "modules/${name}/module.toml must set ssh_port to an integer between 1 and 65535"
        else
          meta
      );

      # NixOS modules (both lima and libvirt backends) get NixOS configurations.
      # Only nixos-lima modules get Lima templates.
      nixosModuleNames = lib.filter (name: lib.hasPrefix "nixos" metadata.${name}.type) moduleNames;
      limaModuleNames = lib.filter (name: metadata.${name}.type == "nixos-lima") moduleNames;

      # Combine shared, Lima, and module-specific configuration per VM.
      nixosConfigurations = lib.mapAttrs (
        name: _meta:
        lib.nixosSystem {
          inherit system;
          modules = [
            ./nixos/base.nix
            (modulesDir + "/${name}/nixos.nix")
            nixos-lima.nixosModules.lima
            {
              networking.hostName = "vm-${name}";
            }
          ];
        }
      ) (lib.genAttrs nixosModuleNames (name: metadata.${name}));

      # Build a QEMU disk image and matching Lima template for each system.
      mkImage = cfg: cfg.config.system.build.images.qemu-efi;

      mkTemplate =
        name: cfg:
        let
          meta = metadata.${name};
          image = mkImage cfg;
          imagePath = "${image}/${image.passthru.filePath}";
        in
        # Generate Lima YAML with host mounts and forwarding disabled.
        pkgs.writeText "lima-${name}.yaml" ''
          os: "Linux"
          arch: "x86_64"
          images:
            - location: "${imagePath}"
              arch: "x86_64"
          cpus: ${toString meta.cpus}
          memory: "${toString meta.memory_mib}MiB"
          vmType: "qemu"
          plain: true
          mounts: []
          portForwards: []
          propagateProxyEnv: false
          containerd:
            system: false
            user: false
          ssh:
            localPort: ${toString meta.ssh_port}
            loadDotSSHPubKeys: false
            forwardAgent: false
            forwardX11: false
            forwardX11Trusted: false
          user:
            name: "dev"
            home: "/home/dev"
            shell: "/bin/bash"
            uid: 1000
            passwordlessSudo: false
        '';
    in
    {
      inherit nixosConfigurations;

      packages.${system} = lib.listToAttrs (
        lib.concatMap (
          name:
          let
            cfg = nixosConfigurations.${name};
            isLima = metadata.${name}.type == "nixos-lima";
          in
          [
            {
              name = "${name}-image";
              value = mkImage cfg;
            }
          ]
          ++ lib.optional isLima {
            name = "${name}-template";
            value = mkTemplate name cfg;
          }
        ) nixosModuleNames
      );
    };
}
