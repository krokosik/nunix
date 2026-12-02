{ config, ... }:
{
  flake.modules.nixos.desktop = {
    imports = [
      config.flake.modules.nixos.common
      config.flake.modules.nixos.builder-client
      config.flake.modules.nixos.bluetooth
      config.flake.modules.nixos.kdeconnect
      config.flake.modules.nixos.dsearch
      ../_legacy/modules/desktop
    ];
  };
}
