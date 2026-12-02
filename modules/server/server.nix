{ config, ... }:
{
  flake.modules.nixos.server = {
    imports = [
      config.flake.modules.nixos.common
      config.flake.modules.nixos.builder-cache
      ../_legacy/modules/server
    ];
  };
}
