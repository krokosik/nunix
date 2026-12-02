{ config, ... }:
{
  flake.modules.nixos.desktop = {
    imports = [
      config.flake.modules.nixos.common
      config.flake.modules.nixos.builder-client
      ../_legacy/modules/desktop
    ];
  };
}
