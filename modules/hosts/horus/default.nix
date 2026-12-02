{ config, ... }:
{
  flake.modules.nixos.horus = {
    imports = [
      ../../_legacy/hosts/horus/configuration.nix
      config.flake.modules.nixos.media-share
      config.flake.modules.nixos.boot-limine
      config.flake.modules.nixos.hibernation
      config.flake.modules.nixos.bare-metal
      config.flake.modules.nixos.desktop
      config.flake.modules.nixos.tiling-desktop
    ];
    hardware.facter.reportPath = ./facter.json;
  };
  nunix.hosts.horus = {
    tailscale = {
      ipv4 = "100.122.167.68";
      ipv6 = "fd7a:115c:a1e0::353a:a745";
    };
    userKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKw9/vuQetryM92flnnOazWpHJSfvK9am/JVmUiZLHsu krokosik@horus";
  };
  flake.nixosConfigurations = config.flake.lib.mkNixos "x86_64-linux" "horus";
}
