{ config, ... }:
{
  flake.modules.nixos.osiris = {
    imports = [
      ../../_legacy/hosts/osiris/configuration.nix
      config.flake.modules.nixos.bare-metal
    ];
  };
  flake.nixosConfigurations = config.flake.lib.mkNixos "x86_64-linux" "osiris";
}
