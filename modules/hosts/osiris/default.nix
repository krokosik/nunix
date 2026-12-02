{ config, ... }:
{
  flake.modules.nixos.osiris = {
    imports = [
      ../../_legacy/hosts/osiris/configuration.nix
      config.flake.modules.nixos.btop-intel-gpu
      config.flake.modules.nixos.intel-gpu
      config.flake.modules.nixos.boot
      config.flake.modules.nixos.zfs
      config.flake.modules.nixos.hindsight-server
      config.flake.modules.nixos.bare-metal
      config.flake.modules.nixos.server
      config.flake.modules.nixos.ingress-wireguard
    ];
    hardware.facter.reportPath = ./facter.json;
  };
  nunix.hosts.osiris = {
    tailscale = {
      ipv4 = "100.100.250.77";
      ipv6 = "fd7a:115c:a1e0::ec3a:fa4d";
    };
    hostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICe/ngBcMq4U617INsnKl/8aNqp+zqRe/QmE+cVrfuyL";
    userKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAID7sOgLyyDNodmu4kHYGbFWfKhYIQYRIxBRCBaPTD2vU krokosik@osiris";
  };
  flake.nixosConfigurations = config.flake.lib.mkNixos "x86_64-linux" "osiris";
}
