{ config, ... }:
{
  flake.modules.nixos.isis = {
    imports = [
      ../../_legacy/hosts/isis/configuration.nix
      config.flake.modules.nixos.media-share
      config.flake.modules.nixos.btop-intel-gpu
      config.flake.modules.nixos.boot-limine
      config.flake.modules.nixos.hibernation
      config.flake.modules.nixos.bare-metal
      config.flake.modules.nixos.desktop
      config.flake.modules.nixos.tiling-desktop
    ];
    hardware.facter.reportPath = ./facter.json;
  };
  nunix.hosts.isis = {
    tailscale = {
      ipv4 = "100.91.232.49";
      ipv6 = "fd7a:115c:a1e0::fd2c:e832";
    };
    userKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPt1+HyL2KLfuEfNmOsSciwfIWmJMrEUAgpHbwg6iyIF krokosik@isis";
  };
  flake.nixosConfigurations = config.flake.lib.mkNixos "x86_64-linux" "isis";
}
