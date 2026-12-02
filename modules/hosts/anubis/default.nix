{ config, ... }:
{
  flake.modules.nixos.anubis = {
    imports = [
      ../../_legacy/hosts/anubis/configuration.nix
      config.flake.modules.nixos.boot
      config.flake.modules.nixos.zfs
      config.flake.modules.nixos.server
      config.flake.modules.nixos.ingress-wireguard
      config.flake.modules.nixos.anubis-crowdsec
      config.flake.modules.nixos.anubis-haproxy
    ];
    hardware.facter.reportPath = ./facter.json;
  };
  nunix.hosts.anubis = {
    tailscale = {
      ipv4 = "100.72.36.37";
      ipv6 = "fd7a:115c:a1e0::2c3a:2426";
    };
    hostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGV4rBomKDF6oD/H0gTHK7kcw2Id36RLQ5SLMy03qUer";
    userKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGUTKDQm7saPW6jNaNQUgrABtzK3M8vQssCCCXLRryrG krokosik@anubis";
  };
  flake.nixosConfigurations = config.flake.lib.mkNixos "aarch64-linux" "anubis";
}
