{ config, ... }:
{
  flake.modules.nixos.desktop = {
    imports = [
      config.flake.modules.nixos.common
      config.flake.modules.nixos.builder-client
      config.flake.modules.nixos.bluetooth
      ../_legacy/modules/desktop
    ];
  };
}
