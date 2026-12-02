{ config, ... }:
{
  flake.modules.nixos.common = {
    imports = [
      config.flake.modules.nixos.firewall
      config.flake.modules.nixos.sops
      config.flake.modules.nixos.ssh
      config.flake.modules.nixos.users
      config.flake.modules.nixos.nix
      ../_legacy/modules/common
    ];
  };
}
