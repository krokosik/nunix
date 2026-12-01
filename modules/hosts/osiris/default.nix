{ config, ... }:
{
  flake.modules.nixos.osiris = {
    imports = [ ../../_legacy/hosts/osiris/configuration.nix ];
  };
  flake.nixosConfigurations = config.flake.lib.mkNixos "x86_64-linux" "osiris";
}
