{ config, ... }:
{
  flake.modules.nixos.osiris = {
    imports = [
      ../../_legacy/hosts/osiris/configuration.nix
      config.flake.modules.nixos.btop-intel-gpu
      config.flake.modules.nixos.intel-gpu
      config.flake.modules.nixos.boot
      config.flake.modules.nixos.zfs
      config.flake.modules.nixos.postgresql
      config.flake.modules.nixos.traefik
      config.flake.modules.nixos.authentik
      config.flake.modules.nixos.authentik-flows
      config.flake.modules.nixos.authentik-google
      config.flake.modules.nixos.crowdsec
      config.flake.modules.nixos.geoipupdate
      config.flake.modules.nixos.ip2location
      config.flake.modules.nixos.nfs
      config.flake.modules.nixos.storage-backups
      config.flake.modules.nixos.garage
      config.flake.modules.nixos.niks3-server
      config.flake.modules.nixos.actualbudget
      config.flake.modules.nixos.bentopdf
      config.flake.modules.nixos.convertx
      config.flake.modules.nixos.homepage
      config.flake.modules.nixos.immich
      config.flake.modules.nixos.livesync
      config.flake.modules.nixos.nixflix
      config.flake.modules.nixos.psitransfer
      config.flake.modules.nixos.splitpro
      config.flake.modules.nixos.observability-stack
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
