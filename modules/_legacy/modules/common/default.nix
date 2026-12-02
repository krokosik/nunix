{ inputs, ... }:
{
  imports = [
    ../../home-manager/home-manager.nix
    inputs.home-manager.nixosModules.home-manager
    inputs.sops-nix.nixosModules.sops
    ./oci-containers.nix
    ./niks3.nix
    ./options.nix
    ./observability.nix
    ./run0.nix
    ./fwupd.nix
    ./smartmon.nix
    ./timesyncd.nix
    ./tz_locale.nix
  ];
}
