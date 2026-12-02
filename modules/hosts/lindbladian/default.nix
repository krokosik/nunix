{ config, ... }:
{
  flake.modules.nixos.lindbladian = {
    imports = [
      ../../_legacy/hosts/lindbladian/configuration.nix
      config.flake.modules.nixos.mathematica
      config.flake.modules.nixos.boot-limine
      config.flake.modules.nixos.hindsight-worker
      config.flake.modules.nixos.bare-metal
      config.flake.modules.nixos.desktop
      config.flake.modules.nixos.tiling-desktop
      config.flake.modules.nixos.dsearch-indexer
    ];
    hardware.facter.reportPath = ./facter.json;
  };
  nunix.hosts.lindbladian = {
    user = "wkrokosz";
    tailscale = {
      ipv4 = "100.72.103.81";
      ipv6 = "fd7a:115c:a1e0::792c:6752";
    };
    userKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICKQ6w8k1Jk8JMK+QZXYgu57e+OChXEoHFiPt7T8PEcE wkrokosz@lindbladian";
  };
  nunix.workstations.lindbladian = { };
  flake.nixosConfigurations = config.flake.lib.mkNixos "x86_64-linux" "lindbladian";
}
