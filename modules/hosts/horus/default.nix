{ config, ... }:
{
  flake.modules.nixos.horus = {
    imports = [
      ../../_legacy/hosts/horus/configuration.nix
      config.flake.modules.nixos.bare-metal
    ];
  };
  flake.nixosConfigurations = config.flake.lib.mkNixos "x86_64-linux" "horus";
}
