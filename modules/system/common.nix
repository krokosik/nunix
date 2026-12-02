{ config, ... }:
{
  flake.modules.nixos.common = {
    imports = [
      config.flake.modules.nixos.resolved
      config.flake.modules.nixos.packages
      config.flake.modules.nixos.dev
      config.flake.modules.nixos.env
      config.flake.modules.nixos.comma
      config.flake.modules.nixos.avahi
      config.flake.modules.nixos.firewall
      config.flake.modules.nixos.sops
      config.flake.modules.nixos.ssh
      config.flake.modules.nixos.users
      config.flake.modules.nixos.nix
      ../_legacy/modules/common
    ];
  };
}
