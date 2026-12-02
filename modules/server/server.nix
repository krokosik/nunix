{ config, ... }:
{
  flake.modules.nixos.server = {
    imports = [
      config.flake.modules.nixos.common
      ../_legacy/modules/server
    ];
  };
}
