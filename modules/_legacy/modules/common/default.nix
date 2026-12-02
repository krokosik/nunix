{ inputs, ... }:
{
  imports = [
    ../../home-manager/home-manager.nix
    inputs.home-manager.nixosModules.home-manager
    inputs.sops-nix.nixosModules.sops
    ./avahi.nix
    ./comma.nix
    ./env.nix
    ./dev.nix
    ./firewall.nix
    ./nix.nix
    ./oci-containers.nix
    ./niks3.nix
    ./options.nix
    ./observability.nix
    ./packages.nix
    ./resolved.nix
    ./run0.nix
    ./fwupd.nix
    ./smartmon.nix
    ./ssh.nix
    ./sops.nix
    ./timesyncd.nix
    ./tz_locale.nix
    ./users.nix
  ];
}
