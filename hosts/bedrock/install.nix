{ inputs, ... }:
{
  imports = [
    ./configuration.nix
    ./disko.nix
    inputs.disko.nixosModules.disko
  ];
}
