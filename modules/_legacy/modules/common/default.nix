{ inputs, ... }:
{
  imports = [
    ../../home-manager/home-manager.nix
    inputs.home-manager.nixosModules.home-manager
    inputs.sops-nix.nixosModules.sops
    ./fwupd.nix
  ];
}
