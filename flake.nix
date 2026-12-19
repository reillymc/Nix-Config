{
  description = "Nixos config flake";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.11";
    nixpkgs-unstable.url = "github:nixos/nixpkgs/nixos-unstable";
    home-manager = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    agenix = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    secrets = {
      url = "git+ssh://git@github.com/reillymc/Nix-Secrets.git";
      flake = false;
    };
    impermanence = {
      url = "github:nix-community/impermanence";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };
    microvm = {
      url = "github:microvm-nix/microvm.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    docs = {
      url = "path:./docs";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };
  };

  outputs =
    {
      nixpkgs,
      nixpkgs-unstable,
      home-manager,
      agenix,
      impermanence,
      microvm,
      docs,
      ...
    }@inputs:
    let
      lib = nixpkgs.lib;
      system = "x86_64-linux";

      hosts = {
        terra = {
          modules = [
            microvm.nixosModules.host
            home-manager.nixosModules.default
            ./hosts/terra/default.nix
          ];
        };
        slate = {
          modules = [
            home-manager.nixosModules.default
            ./hosts/slate/default.nix
          ];
        };
        bedrock = {
          modules = [ ./hosts/bedrock/default.nix ];
          install = [ ./hosts/bedrock/install.nix ];
        };
      };

      defaultModules = [
        agenix.nixosModules.default
        impermanence.nixosModules.impermanence
      ];

      mkHost =
        hostname: hostModules:
        lib.nixosSystem {
          specialArgs = {
            inherit inputs hostname nixpkgs-unstable;
            secrets = (import inputs.secrets).${hostname};
          };
          modules = defaultModules ++ hostModules;
        };

      installConfigs = lib.mapAttrs' (
        hostname: spec: lib.nameValuePair "${hostname}-install" (mkHost hostname spec.install)
      ) (lib.filterAttrs (_: spec: spec ? install) hosts);
    in
    {
      nixosConfigurations =
        lib.mapAttrs (hostname: spec: mkHost hostname spec.modules) hosts // installConfigs;

      packages.${system} = {
        docs = docs.packages.${system}.docs;
      };
    };
}
