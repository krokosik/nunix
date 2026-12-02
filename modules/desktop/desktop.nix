{ config, ... }:
{
  flake.modules.nixos.desktop = {
    imports = [
      config.flake.modules.nixos.common
      ../_legacy/modules/desktop
    ];
  };
}
