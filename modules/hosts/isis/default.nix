{ config, ... }:
{
  flake.modules.nixos.isis = {
    imports = [
      ../../_legacy/hosts/isis/configuration.nix
      config.flake.modules.nixos.bare-metal
    ];
  };
  flake.nixosConfigurations = config.flake.lib.mkNixos "x86_64-linux" "isis";
}
