{
  description = "Declarative NixOS development VMs";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";

  outputs = { nixpkgs, ... }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
    in
    {
      packages.${system}.nixos-rebuild = pkgs.nixos-rebuild-ng;

      nixosConfigurations.nix_test = nixpkgs.lib.nixosSystem {
        inherit system;

        modules = [
          ./nixos/base.nix
          ./modules/nix_test/nixos.nix
          {
            networking.hostName = "vm-nix_test";
          }
        ];
      };
    };
}
